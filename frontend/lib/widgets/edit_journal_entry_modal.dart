import 'package:flutter/material.dart';

import '../core/models/apex_models.dart';
import '../core/services/apex_scope.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/utils/currency_formatter.dart';

/// Shared modal for editing an existing balanced Journal Entry with mandatory audit reason.
/// Reused by both Journal Entries and Accounts & Ledgers drilldowns.
class EditJournalEntryModal extends StatefulWidget {
  final JournalEntryModel entry;
  final Future<void> Function(
    String description,
    String reasonNote,
    List<JournalLineModel> lines,
  ) onSaved;

  const EditJournalEntryModal({
    super.key,
    required this.entry,
    required this.onSaved,
  });

  /// Opens the shared edit modal and persists edits directly via `ApexStore.editJournal`.
  static Future<void> show(BuildContext context, {required JournalEntryModel entry}) {
    final store = ApexScope.of(context).apexStore;
    final messenger = ScaffoldMessenger.of(context);
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => EditJournalEntryModal(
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
                      if (l.partyId != null && l.partyId!.isNotEmpty) 'partyId': l.partyId,
                    })
                .toList(),
          });
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                res.success
                    ? 'Updated ${entry.referenceNumber} with audit revision.'
                    : res.message,
              ),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  @override
  State<EditJournalEntryModal> createState() => _EditJournalEntryModalState();
}

class _EditableJournalLine {
  String accountCode;
  String accountName;
  String? partyId;
  final TextEditingController debitCtrl;
  final TextEditingController creditCtrl;
  final TextEditingController descCtrl;

  _EditableJournalLine({
    required this.accountCode,
    required this.accountName,
    this.partyId,
    double debit = 0.0,
    double credit = 0.0,
    String description = '',
  })  : debitCtrl = TextEditingController(text: debit > 0 ? debit.toStringAsFixed(3) : '0.000'),
        creditCtrl = TextEditingController(text: credit > 0 ? credit.toStringAsFixed(3) : '0.000'),
        descCtrl = TextEditingController(text: description);

  double get debit => double.tryParse(debitCtrl.text.trim()) ?? 0.0;
  double get credit => double.tryParse(creditCtrl.text.trim()) ?? 0.0;

  void dispose() {
    debitCtrl.dispose();
    creditCtrl.dispose();
    descCtrl.dispose();
  }
}

class _EditJournalEntryModalState extends State<EditJournalEntryModal> {
  late TextEditingController _descCtrl;
  late TextEditingController _reasonCtrl;
  late List<_EditableJournalLine> _lines;
  bool _didLoadAccounts = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _descCtrl = TextEditingController(text: widget.entry.description);
    _reasonCtrl = TextEditingController();
    _lines = widget.entry.lines
        .map(
          (l) => _EditableJournalLine(
            accountCode: l.accountCode,
            accountName: l.accountName,
            partyId: l.partyId,
            debit: l.debit,
            credit: l.credit,
            description: l.description,
          ),
        )
        .toList();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didLoadAccounts) {
      _didLoadAccounts = true;
      final store = ApexScope.of(context).apexStore;
      if (store.chartOfAccounts.isEmpty) {
        store.loadAccounting();
      }
      if (store.parties.isEmpty) {
        store.loadParties(role: 'ALL', includeInactive: false);
      }
    }
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    _reasonCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  double get totalDebits => _lines.fold(0.0, (sum, l) => sum + l.debit);
  double get totalCredits => _lines.fold(0.0, (sum, l) => sum + l.credit);
  double get variance => totalDebits - totalCredits;
  List<_EditableJournalLine> get _nonZeroLines =>
      _lines.where((l) => l.debit > 0 || l.credit > 0).toList();
  bool get isBalanced =>
      variance.abs() < 0.001 && totalDebits > 0 && _nonZeroLines.length >= 2;
  bool get hasMissingControlParty => _nonZeroLines.any(
        (l) => (l.accountCode == '1200' || l.accountCode == '2010') && (l.partyId == null || l.partyId!.isEmpty),
      );

  void _addLine(List<AccountModel> accounts) {
    final code = accounts.isNotEmpty ? accounts.first.code : '5020';
    final name = accounts.isNotEmpty ? accounts.first.name : 'Inventory Write-Off & Damage';
    setState(() {
      _lines.add(
        _EditableJournalLine(
          accountCode: code,
          accountName: name,
        ),
      );
    });
  }

  void _removeLine(int idx) {
    if (_lines.length <= 2) return;
    setState(() {
      final removed = _lines.removeAt(idx);
      removed.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final accounts = List<AccountModel>.from(store.chartOfAccounts)
      ..sort((a, b) => a.code.compareTo(b.code));
    final knownCodes = accounts.map((a) => a.code).toSet();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 820,
        constraints: const BoxConstraints(maxHeight: 680),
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
                      Text(
                        'Edit Journal Entry - ${widget.entry.referenceNumber}',
                        style: AppTypography.sectionHeading,
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                  ),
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
                  hintText: 'e.g. Reclassified COGS to 5020 Inventory Write-Off & Damage',
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Journal Lines (Debits must equal Credits, min 2 non-zero lines)',
                    style: AppTypography.cardHeading.copyWith(fontSize: 13),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isSaving ? null : () => _addLine(accounts),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add Ledger Line'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ...List.generate(_lines.length, (idx) {
                final line = _lines[idx];
                final dropdownItems = <DropdownMenuItem<String>>[
                  if (!knownCodes.contains(line.accountCode))
                    DropdownMenuItem<String>(
                      value: line.accountCode,
                      child: Text(
                        '${line.accountCode} - ${line.accountName}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ...accounts.map(
                    (a) => DropdownMenuItem<String>(
                      value: a.code,
                      child: Text(
                        '${a.code} - ${a.name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ];

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 4,
                        child: DropdownButtonFormField<String>(
                          value: line.accountCode,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Ledger Account',
                            isDense: true,
                          ),
                          items: dropdownItems,
                          onChanged: _isSaving
                              ? null
                              : (code) {
                                  if (code == null) return;
                                  final picked = accounts.where((a) => a.code == code).firstOrNull;
                                  setState(() {
                                    line.accountCode = code;
                                    line.accountName = picked?.name ?? line.accountName;
                                    if (code != '1200' && code != '2010') {
                                      line.partyId = null;
                                    }
                                  });
                                },
                        ),
                      ),
                      if (line.accountCode == '1200' || line.accountCode == '2010') ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: DropdownButtonFormField<String>(
                            value: (line.partyId != null &&
                                    (line.accountCode == '1200'
                                            ? store.receivableParties
                                            : store.payableParties)
                                        .any((p) => p.id == line.partyId))
                                ? line.partyId
                                : null,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: line.accountCode == '1200' ? 'Customer Party *' : 'Supplier Party *',
                              isDense: true,
                            ),
                            items: (line.accountCode == '1200' ? store.receivableParties : store.payableParties)
                                .map((p) => DropdownMenuItem(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: _isSaving ? null : (pid) => setState(() => line.partyId = pid),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: line.descCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Line Note',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: line.debitCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Debit (BHD)', isDense: true),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: line.creditCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Credit (BHD)', isDense: true),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: _lines.length <= 2
                            ? 'Minimum 2 lines required'
                            : 'Delete ledger line',
                        onPressed: _isSaving || _lines.length <= 2 ? null : () => _removeLine(idx),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: _lines.length <= 2 ? AppColors.mutedText : AppColors.danger,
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
              const SizedBox(height: 16),
              if (!isBalanced ||
                  hasMissingControlParty ||
                  _descCtrl.text.trim().length < 3 ||
                  _reasonCtrl.text.trim().length < 3)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    !isBalanced
                        ? 'Total Debits must equal Total Credits (min 2 non-zero lines).'
                        : (hasMissingControlParty
                            ? 'Select a Customer/Supplier Party on every 1200 AR or 2010 AP line.'
                            : (_descCtrl.text.trim().length < 3
                                ? 'Entry Description must be at least 3 characters.'
                                : 'Add a short Revision Audit Reason (min 3 chars) above to save.')),
                    style: AppTypography.metadata.copyWith(
                      color: (!isBalanced || hasMissingControlParty) ? AppColors.danger : AppColors.secondaryText,
                    ),
                    textAlign: TextAlign.right,
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _isSaving ||
                            !isBalanced ||
                            hasMissingControlParty ||
                            _descCtrl.text.trim().length < 3 ||
                            _reasonCtrl.text.trim().length < 3
                        ? null
                        : () async {
                            final desc = _descCtrl.text.trim();
                            final reason = _reasonCtrl.text.trim();
                            final payloadLines = _nonZeroLines
                                .map(
                                  (l) => JournalLineModel(
                                    accountCode: l.accountCode,
                                    accountName: l.accountName,
                                    debit: l.debit,
                                    credit: l.credit,
                                    description: l.descCtrl.text.trim(),
                                    partyId: l.partyId,
                                  ),
                                )
                                .toList();
                            setState(() => _isSaving = true);
                            await widget.onSaved(desc, reason, payloadLines);
                            if (context.mounted) Navigator.pop(context);
                          },
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.save_outlined, size: 16),
                    label: Text(_isSaving ? 'Saving...' : 'Save & Record Audit Log'),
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
