import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/receipt_pdf_helper.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/status_badge.dart';

/// Exports a standardized Official Payment Voucher PDF (`PV-*`) with triple signature blocks.
Future<void> exportPaymentVoucherPdf(BuildContext context, PaymentVoucherModel pv) async {
  final scope = ApexScope.of(context);
  final company = scope.authService.currentCompany;
  final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

  final pdfBytes = ReceiptPdfHelper.buildVoucherPdf(
    companyName: company?.name ?? 'Apex Business',
    crNumber: company?.crNumber,
    vatNumber: company?.vatNumber,
    isReceiptVoucher: false,
    voucherNumber: pv.voucherNumber,
    dateStr: DateFormat('yyyy-MM-dd').format(pv.issueDate),
    partyLabel: pv.paidTo ?? pv.supplierName,
    paymentMethod: pv.paymentMethod,
    amount: pv.amount,
    cashAmount: pv.cashAmount,
    bankAmount: pv.bankAmount,
    linkedDocNumber: pv.billNumber,
    reference: pv.reference,
    journalEntryNumber: pv.journalEntryNumber,
    notes: pv.notes,
    status: pv.status,
  );

  final savedPath = await PlatformHelper.saveFileToDirectory(
    folder,
    'PaymentVoucher_${pv.voucherNumber}.pdf',
    pdfBytes,
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        savedPath.isNotEmpty
            ? 'Payment Voucher PDF exported: $savedPath'
            : 'Generated Payment Voucher PDF (${pdfBytes.length} bytes).',
      ),
      backgroundColor: AppColors.primaryAccent,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Modal dialog for issuing an official Payment Voucher (`PV-YYYY-XXXX`).
class CreatePaymentVoucherModal extends StatefulWidget {
  final PurchaseBillModel? initialBill;
  final VoidCallback onCreated;

  const CreatePaymentVoucherModal({super.key, this.initialBill, required this.onCreated});

  @override
  State<CreatePaymentVoucherModal> createState() => _CreatePaymentVoucherModalState();
}

class _CreatePaymentVoucherModalState extends State<CreatePaymentVoucherModal> {
  String? _supplierId;
  String? _billId;
  String? _expenseAccountId;
  String _paymentMethod = 'BANK';
  final _amountCtrl = TextEditingController();
  final _paidToCtrl = TextEditingController();
  final _referenceCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final bill = widget.initialBill;
    if (bill != null) {
      _billId = bill.id;
      _supplierId = bill.supplierId;
      _paidToCtrl.text = bill.vendorCompany;
      _amountCtrl.text = bill.balanceDue.toStringAsFixed(3);
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _paidToCtrl.dispose();
    _referenceCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final store = ApexScope.of(context).apexStore;
    final amt = double.tryParse(_amountCtrl.text) ?? 0.0;
    if (amt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid disbursement amount > 0 BHD.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    final res = await store.createPaymentVoucher({
      if (_supplierId != null) 'supplierId': _supplierId,
      if (_billId != null) 'billId': _billId,
      if (_billId == null && _expenseAccountId != null) 'expenseAccountId': _expenseAccountId,
      'paymentMethod': _paymentMethod,
      'amount': amt,
      if (_paidToCtrl.text.trim().isNotEmpty) 'paidTo': _paidToCtrl.text.trim(),
      if (_referenceCtrl.text.trim().isNotEmpty) 'reference': _referenceCtrl.text.trim(),
      if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
    });
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
      Navigator.pop(context);
      widget.onCreated();
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final openBills = store.purchaseBills.where((b) => b.balanceDue > 0.001 && b.status != 'Cancelled').toList();
    final debitAccounts = store.chartOfAccounts
        .where((a) => a.category == 'EXPENSE' || a.code == '2010' || a.code == '5010')
        .toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: SizedBox(
        width: 520,
        child: Padding(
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
                      const Icon(Icons.payments_outlined, color: AppColors.primaryAccent),
                      const SizedBox(width: 10),
                      Text('Issue Payment Voucher (PV)', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Discharges Supplier Bills (Dr AP 2010) or direct expenses via Cash/Bank (Cr 1010/1020).',
                style: AppTypography.metadata,
              ),
              const Divider(height: 18),
              DropdownButtonFormField<String?>(
                initialValue: _billId,
                decoration: const InputDecoration(labelText: 'Settle Open Supplier Bill (Optional)'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Standalone Supplier / Expense Payout')),
                  ...openBills.map(
                    (b) => DropdownMenuItem<String?>(
                      value: b.id,
                      child: Text(
                        '${b.billNumber} - ${b.vendorCompany} (Due ${b.balanceDue.toStringAsFixed(3)})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (v) {
                  setState(() {
                    _billId = v;
                    if (v != null) {
                      final bill = openBills.where((b) => b.id == v).firstOrNull;
                      if (bill != null) {
                        _supplierId = bill.supplierId;
                        _paidToCtrl.text = bill.vendorCompany;
                        _amountCtrl.text = bill.balanceDue.toStringAsFixed(3);
                      }
                    }
                  });
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: _supplierId,
                      decoration: const InputDecoration(labelText: 'Supplier (Optional)'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('General Payee')),
                        ...store.suppliers.map(
                          (s) => DropdownMenuItem<String?>(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis)),
                        ),
                      ],
                      onChanged: (v) => setState(() => _supplierId = v),
                    ),
                  ),
                  if (_billId == null) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String?>(
                        initialValue: _expenseAccountId,
                        decoration: const InputDecoration(labelText: 'Debit Ledger Account'),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('2010 - Accounts Payable')),
                          ...debitAccounts.map(
                            (a) => DropdownMenuItem<String?>(
                              value: a.id,
                              child: Text('${a.code} - ${a.name}', overflow: TextOverflow.ellipsis),
                            ),
                          ),
                        ],
                        onChanged: (v) => setState(() => _expenseAccountId = v),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _paymentMethod,
                      decoration: const InputDecoration(labelText: 'Paid From'),
                      items: const [
                        DropdownMenuItem(value: 'BANK', child: Text('Bank Wire / Cheque (1020)')),
                        DropdownMenuItem(value: 'CASH', child: Text('Cash Drawer (1010)')),
                        DropdownMenuItem(value: 'SPLIT', child: Text('Split (50/50)')),
                      ],
                      onChanged: (v) => setState(() => _paymentMethod = v ?? 'BANK'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Amount Paid (BHD) *'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _paidToCtrl,
                      decoration: const InputDecoration(labelText: 'Paid To (Printed Name)'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _referenceCtrl,
                      decoration: const InputDecoration(labelText: 'Cheque / Transfer Ref #'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notesCtrl,
                decoration: const InputDecoration(labelText: 'Particulars / Narration'),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _isSubmitting ? null : _submit,
                    icon: _isSubmitting
                        ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text('Post Payment Voucher'),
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

/// Sub-tab section displaying Official Payment Vouchers (`PV-YYYY-XXXX`).
class PaymentVouchersSection extends StatelessWidget {
  final List<PaymentVoucherModel> vouchers;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final DateTimeRange? dateRange;
  final ValueChanged<DateTimeRange?>? onDateRangeChanged;
  final VoidCallback onCreateVoucher;

  const PaymentVouchersSection({
    super.key,
    required this.vouchers,
    required this.searchQuery,
    required this.onSearchChanged,
    this.dateRange,
    this.onDateRangeChanged,
    required this.onCreateVoucher,
  });

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final q = searchQuery.trim().toLowerCase();
    final filtered = vouchers.where((v) {
      if (!matchesDateRange(v.issueDate, dateRange)) return false;
      if (q.isEmpty) return true;
      return v.voucherNumber.toLowerCase().contains(q) ||
          v.supplierName.toLowerCase().contains(q) ||
          (v.paidTo ?? '').toLowerCase().contains(q) ||
          (v.reference ?? '').toLowerCase().contains(q);
    }).toList();

    final postedTotal = filtered.where((v) => !v.isVoid).fold(0.0, (s, v) => s + v.amount);
    final cashTotal = filtered.where((v) => !v.isVoid).fold(0.0, (s, v) => s + v.cashAmount);
    final bankTotal = filtered.where((v) => !v.isVoid).fold(0.0, (s, v) => s + v.bankAmount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: onSearchChanged,
                decoration: const InputDecoration(
                  hintText: 'Search payment vouchers by PV #, payee, cheque/transfer ref...',
                  prefixIcon: Icon(Icons.search, size: 20),
                ),
              ),
            ),
            if (onDateRangeChanged != null) ...[
              const SizedBox(width: 10),
              DateRangeFilterButton(
                selectedRange: dateRange,
                onChanged: onDateRangeChanged!,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            _pvKpi('Total Disbursed', CurrencyFormatter.formatBHD(postedTotal), Icons.payments_outlined, AppColors.primaryAccent),
            const SizedBox(width: 14),
            _pvKpi('Cash Paid (1010)', CurrencyFormatter.formatBHD(cashTotal), Icons.money_outlined, AppColors.warning),
            const SizedBox(width: 14),
            _pvKpi('Bank Paid (1020)', CurrencyFormatter.formatBHD(bankTotal), Icons.account_balance_outlined, AppColors.secondaryText),
          ],
        ),
        const SizedBox(height: 20),
        AppCard(
          title: 'Official Payment Vouchers (PV)',
          subtitle: 'Outgoing cash/bank disbursements discharging AP (2010) or direct expenses',
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                  child: Center(
                    child: Column(
                      children: [
                        Text('No Payment Vouchers recorded yet.', style: AppTypography.cardHeading),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: onCreateVoucher,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Issue Payment Voucher'),
                        ),
                      ],
                    ),
                  ),
                )
              : Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.5),
                    1: FlexColumnWidth(2.0),
                    2: FlexColumnWidth(1.4),
                    3: FlexColumnWidth(1.2),
                    4: FlexColumnWidth(1.4),
                    5: FlexColumnWidth(1.1),
                    6: FlexColumnWidth(1.5),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('PV #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Paid To', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Bill / Account', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Method', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Amount (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((pv) => TableRow(
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                          children: [
                            Padding(padding: const EdgeInsets.all(12), child: Text(pv.voucherNumber, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                            Padding(padding: const EdgeInsets.all(12), child: Text(pv.paidTo ?? pv.supplierName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis)),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                pv.billNumber ?? (pv.expenseAccountCode != null ? '${pv.expenseAccountCode} ${pv.expenseAccountName ?? ''}' : pv.reference ?? 'AP 2010'),
                                style: AppTypography.metadata,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Padding(padding: const EdgeInsets.all(12), child: Text(pv.paymentMethod, style: AppTypography.metadata)),
                            Padding(padding: const EdgeInsets.all(12), child: Text(CurrencyFormatter.formatBHD(pv.amount, includeSymbol: false), textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                            Padding(padding: const EdgeInsets.all(12), child: Center(child: StatusBadge.fromStatus(pv.displayStatus))),
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 2,
                                children: [
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16, color: AppColors.secondaryText),
                                    tooltip: 'Export Official PV PDF',
                                    onPressed: () => exportPaymentVoucherPdf(context, pv),
                                  ),
                                  if (!pv.isVoid)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      icon: const Icon(Icons.block, size: 16, color: AppColors.danger),
                                      tooltip: 'Void Voucher (Reverses GL)',
                                      onPressed: () async {
                                        final res = await store.voidPaymentVoucher(pv.id);
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
                                        }
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ],
                        )),
                  ],
                ),
        ),
      ],
    );
  }
}

Widget _pvKpi(String title, String val, IconData icon, Color color) {
  return Expanded(
    child: Container(
      padding: const EdgeInsets.all(16),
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
                Text(title, style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Text(val, style: AppTypography.sectionHeading.copyWith(color: color, fontSize: 16), overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          Icon(icon, size: 20, color: color),
        ],
      ),
    ),
  );
}
