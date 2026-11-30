import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/models/apex_models.dart';
import '../core/services/apex_scope.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/utils/currency_formatter.dart';
import '../core/widgets/app_card.dart';
import '../core/widgets/status_badge.dart';
import 'edit_journal_entry_modal.dart';

/// Interactive modal for inspecting a full balanced Journal Entry voucher.
/// Provides direct drill-down to any linked Source Invoice / Receipt.
class JournalEntryDetailModal extends StatelessWidget {
  final JournalEntryModel entry;
  final Function(InvoiceModel invoice)? onOpenInvoice;

  const JournalEntryDetailModal({
    super.key,
    required this.entry,
    this.onOpenInvoice,
  });

  static void show(
    BuildContext context, {
    required JournalEntryModel entry,
    Function(InvoiceModel invoice)? onOpenInvoice,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => JournalEntryDetailModal(
        entry: entry,
        onOpenInvoice: onOpenInvoice,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final isReversed = entry.status.toLowerCase() == 'reversed';

    // Find linked invoice if reference or description points to one
    InvoiceModel? linkedInvoice;
    for (final inv in store.invoices) {
      if (inv.id == entry.id ||
          entry.referenceNumber.contains(inv.invoiceNumber) ||
          entry.description.contains(inv.invoiceNumber)) {
        linkedInvoice = inv;
        break;
      }
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.primaryBackground,
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(color: Colors.black26, blurRadius: 18, offset: Offset(0, 8)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                  border: Border(bottom: BorderSide(color: AppColors.border)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.primaryAccent.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.receipt_long, color: AppColors.primaryAccent, size: 22),
                        ),
                        const SizedBox(width: 14),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(entry.referenceNumber, style: AppTypography.cardHeading.copyWith(fontSize: 18)),
                                const SizedBox(width: 10),
                                StatusBadge(
                                  label: entry.status,
                                  variant: isReversed ? BadgeVariant.danger : BadgeVariant.success,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Posted on ${DateFormat('yyyy-MM-dd').format(entry.date)} • Created by ${entry.createdBy}',
                              style: AppTypography.metadata,
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),

              // Voucher Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Description Card
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Transaction Memo / Description', style: AppTypography.metadata),
                                  const SizedBox(height: 4),
                                  Text(entry.description, style: AppTypography.bodyMedium),
                                ],
                              ),
                            ),
                            if (linkedInvoice != null) ...[
                              const SizedBox(width: 16),
                              ElevatedButton.icon(
                                onPressed: () {
                                  Navigator.pop(context);
                                  if (onOpenInvoice != null) {
                                    onOpenInvoice!(linkedInvoice!);
                                  }
                                },
                                icon: const Icon(Icons.description_outlined, size: 16),
                                label: Text('View Invoice ${linkedInvoice.invoiceNumber}'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primaryAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 20),

                      // Double Entry Lines Table
                      AppCard(
                        title: 'Journal Voucher Lines (Double-Entry Balanced)',
                        subtitle: 'General ledger debit and credit distributions',
                        padding: EdgeInsets.zero,
                        child: Table(
                          columnWidths: const {
                            0: FlexColumnWidth(1.2),
                            1: FlexColumnWidth(2.8),
                            2: FlexColumnWidth(1.6),
                            3: FlexColumnWidth(1.6),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(
                                color: AppColors.surfaceSubtle,
                                border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                              ),
                              children: [
                                Padding(padding: const EdgeInsets.all(12), child: Text('Account Code', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('Account Name / Line Desc', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('Debit (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('Credit (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                              ],
                            ),
                            ...entry.lines.map((l) {
                              return TableRow(
                                decoration: const BoxDecoration(
                                  border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                                ),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Text(l.accountCode, style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(l.accountName, style: AppTypography.bodyMedium),
                                        if (l.description.isNotEmpty && l.description != entry.description)
                                          Text(l.description, style: AppTypography.metadata.copyWith(fontSize: 10)),
                                      ],
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Text(
                                      l.debit > 0 ? CurrencyFormatter.formatBHD(l.debit, includeSymbol: false) : '—',
                                      textAlign: TextAlign.right,
                                      style: AppTypography.financialTableAmount,
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Text(
                                      l.credit > 0 ? CurrencyFormatter.formatBHD(l.credit, includeSymbol: false) : '—',
                                      textAlign: TextAlign.right,
                                      style: AppTypography.financialTableAmount,
                                    ),
                                  ),
                                ],
                              );
                            }),
                            // Summary Row
                            TableRow(
                              decoration: const BoxDecoration(
                                color: AppColors.surfaceSubtle,
                                border: Border(top: BorderSide(color: AppColors.border, width: 1.5)),
                              ),
                              children: [
                                const Padding(padding: EdgeInsets.all(12), child: Text('TOTALS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Icon(
                                        entry.isBalanced ? Icons.check_circle : Icons.error,
                                        size: 14,
                                        color: entry.isBalanced ? AppColors.success : AppColors.danger,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        entry.isBalanced ? 'Balanced' : 'Unbalanced',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11,
                                          color: entry.isBalanced ? AppColors.success : AppColors.danger,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    CurrencyFormatter.formatBHD(entry.totalDebit, includeSymbol: false),
                                    textAlign: TextAlign.right,
                                    style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    CurrencyFormatter.formatBHD(entry.totalCredit, includeSymbol: false),
                                    textAlign: TextAlign.right,
                                    style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(12)),
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (linkedInvoice != null && onOpenInvoice != null) ...[
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(context);
                          onOpenInvoice!(linkedInvoice!);
                        },
                        icon: const Icon(Icons.receipt_long, size: 16),
                        label: Text('Open Invoice ${linkedInvoice.invoiceNumber}'),
                      ),
                      const SizedBox(width: 10),
                    ],
                    if (!isReversed && ApexScope.of(context).authService.hasPermission('accounting.journal.edit')) ...[
                      OutlinedButton.icon(
                        onPressed: () {
                          final parentContext = Navigator.of(context).context;
                          Navigator.pop(context);
                          EditJournalEntryModal.show(parentContext, entry: entry);
                        },
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Edit Journal Entry'),
                      ),
                      const SizedBox(width: 10),
                    ],
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
