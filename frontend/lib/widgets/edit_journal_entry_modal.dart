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

class _EditJournalEntryModalState extends State<EditJournalEntryModal> {
  late TextEditingController _descCtrl;
  late TextEditingController _reasonCtrl;
  late List<JournalLineModel> _lines;

  @override
  void initState() {
    super.initState();
    _descCtrl = TextEditingController(text: widget.entry.description);
    _reasonCtrl = TextEditingController();
    _lines = widget.entry.lines
        .map(
          (l) => JournalLineModel(
            accountCode: l.accountCode,
            accountName: l.accountName,
            debit: l.debit,
            credit: l.credit,
            description: l.description,
          ),
        )
        .toList();
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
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
                      Text(
                        'Edit Journal Entry - ${widget.entry.referenceNumber}',
                        style: AppTypography.sectionHeading,
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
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
                  hintText: 'e.g. Corrected supplier amount or re-allocated ledger',
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Journal Lines (Debits must equal Credits)',
                style: AppTypography.cardHeading.copyWith(fontSize: 13),
              ),
              const SizedBox(height: 10),
              ...List.generate(_lines.length, (idx) {
                final line = _lines[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          '${line.accountCode} - ${line.accountName}',
                          style: AppTypography.bodyMedium,
                        ),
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
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: !isBalanced ||
                            _descCtrl.text.trim().length < 3 ||
                            _reasonCtrl.text.trim().length < 3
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
