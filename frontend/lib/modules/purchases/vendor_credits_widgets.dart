import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/status_badge.dart';

/// Apply open Vendor Credit balance against an unpaid Purchase Bill of the same supplier.
Future<void> showApplyVendorCreditDialog(BuildContext context, VendorCreditModel vc) async {
  final store = ApexScope.of(context).apexStore;
  final eligibleBills = store.purchaseBills.where((b) {
    if (b.status == 'Paid' || b.status == 'Cancelled' || b.balanceDue <= 0.001) return false;
    if (b.supplierId != null && b.supplierId!.isNotEmpty && b.supplierId != vc.supplierId) return false;
    return true;
  }).toList();

  if (eligibleBills.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('No eligible unpaid purchase bills found for this supplier.'),
        backgroundColor: AppColors.warning,
      ),
    );
    return;
  }

  PurchaseBillModel targetBill = eligibleBills.firstWhere(
    (b) => b.id == vc.billId,
    orElse: () => eligibleBills.first,
  );
  final maxAmt = vc.remainingCredit < targetBill.balanceDue ? vc.remainingCredit : targetBill.balanceDue;
  final amtCtrl = TextEditingController(text: maxAmt.toStringAsFixed(3));

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        title: Text('Apply Vendor Credit ${vc.creditNumber}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Available Open Credit: ${CurrencyFormatter.formatBHD(vc.remainingCredit)}',
                style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<PurchaseBillModel>(
                initialValue: targetBill,
                decoration: const InputDecoration(labelText: 'Target Supplier Bill'),
                items: eligibleBills
                    .map((b) => DropdownMenuItem(
                          value: b,
                          child: Text('${b.billNumber} • Due: ${CurrencyFormatter.formatBHD(b.balanceDue)}'),
                        ))
                    .toList(),
                onChanged: (b) {
                  if (b == null) return;
                  setModalState(() {
                    targetBill = b;
                    final m = vc.remainingCredit < b.balanceDue ? vc.remainingCredit : b.balanceDue;
                    amtCtrl.text = m.toStringAsFixed(3);
                  });
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount to Apply (BHD)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply Credit')),
        ],
      ),
    ),
  );

  if (confirmed != true || !context.mounted) return;
  final amount = double.tryParse(amtCtrl.text) ?? 0.0;
  final res = await store.applyVendorCredit(vc.id, targetBill.id, amount);
  if (!context.mounted) return;
  if (res.success) SystemSound.play(SystemSoundType.click);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res.message),
      backgroundColor: res.success ? AppColors.success : AppColors.danger,
    ),
  );
}

/// Record cash or bank refund received from a supplier against an open Vendor Credit.
Future<void> showRefundVendorCreditDialog(BuildContext context, VendorCreditModel vc) async {
  final store = ApexScope.of(context).apexStore;
  final amtCtrl = TextEditingController(text: vc.remainingCredit.toStringAsFixed(3));
  final cashCtrl = TextEditingController(text: (vc.remainingCredit / 2).toStringAsFixed(3));
  final bankCtrl = TextEditingController(text: (vc.remainingCredit - (vc.remainingCredit / 2)).toStringAsFixed(3));
  final notesCtrl = TextEditingController();
  String paymentSource = 'BANK';

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        title: Text('Supplier Refund: ${vc.creditNumber}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Open Credit Balance: ${CurrencyFormatter.formatBHD(vc.remainingCredit)}',
                style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: paymentSource,
                decoration: const InputDecoration(labelText: 'Deposited Into Account'),
                items: const [
                  DropdownMenuItem(value: 'BANK', child: Text('Bank Account (1020)')),
                  DropdownMenuItem(value: 'CASH', child: Text('Cash on Hand (1010)')),
                  DropdownMenuItem(value: 'SPLIT', child: Text('Split Deposit (Cash + Bank)')),
                ],
                onChanged: (v) => setModalState(() => paymentSource = v ?? 'BANK'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Refund Received (BHD)'),
                onChanged: (val) {
                  final tot = double.tryParse(val) ?? 0.0;
                  if (paymentSource == 'SPLIT') {
                    setModalState(() {
                      cashCtrl.text = (tot / 2).toStringAsFixed(3);
                      bankCtrl.text = (tot - (tot / 2)).toStringAsFixed(3);
                    });
                  }
                },
              ),
              if (paymentSource == 'SPLIT') ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: cashCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Cash Share (BHD)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: bankCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Bank Share (BHD)'),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'Reference / Note (Optional)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Record Refund Received')),
        ],
      ),
    ),
  );

  if (confirmed != true || !context.mounted) return;
  final amount = double.tryParse(amtCtrl.text) ?? 0.0;
  final res = await store.refundVendorCredit(vc.id, {
    'amount': amount,
    'paymentSource': paymentSource,
    if (paymentSource == 'SPLIT') 'cashAmount': double.tryParse(cashCtrl.text) ?? 0.0,
    if (paymentSource == 'SPLIT') 'bankAmount': double.tryParse(bankCtrl.text) ?? 0.0,
    if (notesCtrl.text.trim().isNotEmpty) 'notes': notesCtrl.text.trim(),
  });
  if (!context.mounted) return;
  if (res.success) SystemSound.play(SystemSoundType.click);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res.message),
      backgroundColor: res.success ? AppColors.success : AppColors.danger,
    ),
  );
}

/// Void an unapplied Vendor Credit with reversing GL entry.
Future<void> showVoidVendorCreditDialog(BuildContext context, VendorCreditModel vc) async {
  final store = ApexScope.of(context).apexStore;
  final reasonCtrl = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Void Vendor Credit ${vc.creditNumber}?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Voiding posts a balanced reversing entry restoring Accounts Payable (2010), Recoverable Input VAT (2110), and Purchase Expense/Inventory.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Void Reason'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
          child: const Text('Void Vendor Credit'),
        ),
      ],
    ),
  );

  if (confirmed != true || !context.mounted) return;
  final res = await store.voidVendorCredit(vc.id, reason: reasonCtrl.text);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res.message),
      backgroundColor: res.success ? AppColors.success : AppColors.danger,
    ),
  );
}

/// Modal preview for inspecting a Vendor Credit and running actions.
void showVendorCreditDetailsDialog(BuildContext context, VendorCreditModel vc) {
  showDialog(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 720,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: const BoxDecoration(
                color: Color(0xFF1E293B),
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.assignment_returned_outlined, color: Colors.white, size: 20),
                      const SizedBox(width: 10),
                      Text(
                        'Vendor Credit — ${vc.creditNumber}',
                        style: AppTypography.sectionHeading.copyWith(color: Colors.white, fontSize: 16),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(vc.supplierName, style: AppTypography.pageHeading.copyWith(fontSize: 20)),
                            if (vc.billNumber != null)
                              Text('Linked Purchase Bill: ${vc.billNumber}', style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent, fontWeight: FontWeight.w600)),
                            if (vc.reason != null && vc.reason!.isNotEmpty)
                              Text('Reason: ${vc.reason}', style: AppTypography.metadata),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            StatusBadge.fromStatus(vc.displayStatus),
                            const SizedBox(height: 6),
                            Text('Date: ${DateFormat('yyyy-MM-dd').format(vc.issueDate)}', style: AppTypography.metadata),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Table(
                        columnWidths: const {
                          0: FlexColumnWidth(4),
                          1: FlexColumnWidth(1),
                          2: FlexColumnWidth(1.5),
                          3: FlexColumnWidth(1.5),
                        },
                        children: [
                          const TableRow(
                            decoration: BoxDecoration(
                              color: Color(0xFFF8FAFC),
                              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                            ),
                            children: [
                              Padding(padding: EdgeInsets.all(10), child: Text('ITEM / DESCRIPTION', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11))),
                              Padding(padding: EdgeInsets.all(10), child: Text('QTY', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11))),
                              Padding(padding: EdgeInsets.all(10), child: Text('UNIT COST', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11))),
                              Padding(padding: EdgeInsets.all(10), child: Text('TOTAL', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11))),
                            ],
                          ),
                          ...vc.items.map((it) => TableRow(
                                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9)))),
                                children: [
                                  Padding(padding: const EdgeInsets.all(10), child: Text(it.description, style: const TextStyle(fontSize: 13))),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('${it.quantity}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 13))),
                                  Padding(padding: const EdgeInsets.all(10), child: Text(CurrencyFormatter.formatBHD(it.unitCost), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13))),
                                  Padding(padding: const EdgeInsets.all(10), child: Text(CurrencyFormatter.formatBHD(it.totalAmount), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                                ],
                              )),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('GL Double-Entry Impact', style: AppTypography.cardHeading.copyWith(fontSize: 12)),
                              const SizedBox(height: 6),
                              Text('Dr 2010 AP: ${CurrencyFormatter.formatBHD(vc.totalAmount)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                              Text('Cr ${vc.reduceStock ? "1300 Inv" : "5010 Cost"}: ${CurrencyFormatter.formatBHD(vc.subtotal)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                              Text('Cr 2110 VAT Input: ${CurrencyFormatter.formatBHD(vc.taxAmount)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 240,
                          child: Column(
                            children: [
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Total Credit:'), Text(CurrencyFormatter.formatBHD(vc.totalAmount), style: const TextStyle(fontWeight: FontWeight.bold))]),
                              const SizedBox(height: 4),
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Applied / Refunded:'), Text(CurrencyFormatter.formatBHD(vc.appliedAmount))]),
                              const Divider(height: 14),
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Remaining Credit:', style: TextStyle(fontWeight: FontWeight.bold)), Text(CurrencyFormatter.formatBHD(vc.remainingCredit), style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryAccent))]),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  if (vc.status != 'VOID' && vc.remainingCredit > 0.001) ...[
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        showApplyVendorCreditDialog(context, vc);
                      },
                      icon: const Icon(Icons.link, size: 16),
                      label: const Text('Apply to Bill'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _VcLineDraft {
  String? productId;
  final TextEditingController descCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController costCtrl;
  String vatTreatment;

  _VcLineDraft({
    this.productId,
    String description = '',
    String qty = '1',
    String unitCost = '0.000',
    this.vatTreatment = 'standard',
  })  : descCtrl = TextEditingController(text: description),
        qtyCtrl = TextEditingController(text: qty),
        costCtrl = TextEditingController(text: unitCost);

  double get quantity => double.tryParse(qtyCtrl.text) ?? 0.0;
  double get unitCost => double.tryParse(costCtrl.text) ?? 0.0;
  double get netAmount => quantity * unitCost;
  double get vatAmount => vatTreatment == 'standard' ? netAmount * 0.10 : 0.0;
  double get totalAmount => netAmount + vatAmount;

  void dispose() {
    descCtrl.dispose();
    qtyCtrl.dispose();
    costCtrl.dispose();
  }
}

/// Modal to record a Supplier Vendor Credit (standalone or linked to an existing Purchase Bill).
class CreateVendorCreditModal extends StatefulWidget {
  final PurchaseBillModel? sourceBill;

  const CreateVendorCreditModal({super.key, this.sourceBill});

  @override
  State<CreateVendorCreditModal> createState() => _CreateVendorCreditModalState();
}

class _CreateVendorCreditModalState extends State<CreateVendorCreditModal> {
  String? _supplierId;
  String? _billId;
  final _reasonCtrl = TextEditingController(text: 'Supplier price discount / Damaged goods return');
  final _notesCtrl = TextEditingController();
  bool _reduceStock = false;
  bool _applyToBill = true;
  bool _submitting = false;
  String? _errorText;
  final List<_VcLineDraft> _lines = [];
  bool _hydrated = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hydrated) return;
    _hydrated = true;

    final store = ApexScope.of(context).apexStore;
    final bill = widget.sourceBill;
    if (bill != null) {
      _billId = bill.id;
      _supplierId = bill.supplierId ??
          store.suppliers
              .where((s) => s.name.toLowerCase() == bill.vendorCompany.toLowerCase())
              .map((s) => s.id)
              .firstOrNull;
      _applyToBill = bill.balanceDue > 0.001;
      if (bill.items.isNotEmpty) {
        for (final it in bill.items) {
          _lines.add(_VcLineDraft(
            productId: it.productId,
            description: it.description,
            qty: it.quantity.toStringAsFixed(it.quantity == it.quantity.roundToDouble() ? 0 : 2),
            unitCost: it.unitCost.toStringAsFixed(3),
            vatTreatment: it.taxRate > 0 ? 'standard' : 'zero',
          ));
        }
      } else {
        _lines.add(_VcLineDraft(
          description: 'Credit adjustment for ${bill.billNumber}',
          qty: '1',
          unitCost: bill.subtotal.toStringAsFixed(3),
          vatTreatment: bill.taxAmount > 0 ? 'standard' : 'zero',
        ));
      }
    } else {
      if (store.suppliers.isNotEmpty) _supplierId = store.suppliers.first.id;
      _lines.add(_VcLineDraft());
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    _notesCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  double get _subtotal => _lines.fold(0.0, (s, l) => s + l.netAmount);
  double get _taxTotal => _lines.fold(0.0, (s, l) => s + l.vatAmount);
  double get _grandTotal => _subtotal + _taxTotal;

  Future<void> _submit() async {
    if (_supplierId == null || _supplierId!.isEmpty) {
      setState(() => _errorText = 'Please select a valid supplier.');
      return;
    }
    final validLines = _lines.where((l) => l.descCtrl.text.trim().length >= 2 && l.quantity > 0).toList();
    if (validLines.isEmpty || _grandTotal <= 0) {
      setState(() => _errorText = 'Add at least one item line with positive credit value.');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final store = ApexScope.of(context).apexStore;
    final res = await store.createVendorCredit({
      'supplierId': _supplierId,
      if (_billId != null && _billId!.isNotEmpty) 'billId': _billId,
      if (_reasonCtrl.text.trim().isNotEmpty) 'reason': _reasonCtrl.text.trim(),
      if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
      'reduceStock': _reduceStock,
      'applyToBill': _applyToBill,
      'items': validLines
          .map((l) => {
                if (l.productId != null) 'productId': l.productId,
                'description': l.descCtrl.text.trim(),
                'quantity': l.quantity,
                'unitCost': l.unitCost,
                'taxRate': l.vatTreatment == 'standard' ? 0.10 : 0.0,
              })
          .toList(),
    });

    if (!mounted) return;
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message), backgroundColor: AppColors.success),
      );
    } else {
      setState(() {
        _submitting = false;
        _errorText = res.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final eligibleBills = store.purchaseBills
        .where((b) => b.status != 'Cancelled' && (_supplierId == null || b.supplierId == null || b.supplierId == _supplierId))
        .toList();

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 780,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: const BoxDecoration(
                color: Color(0xFF0F172A),
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.assignment_returned_outlined, color: Colors.white, size: 20),
                      const SizedBox(width: 10),
                      Text(
                        widget.sourceBill != null
                            ? 'Record Vendor Credit for ${widget.sourceBill!.billNumber}'
                            : 'Record Supplier Vendor Credit',
                        style: AppTypography.sectionHeading.copyWith(color: Colors.white, fontSize: 16),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(context, false),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_errorText != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: AppColors.dangerLight,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.danger),
                        ),
                        child: Text(_errorText!, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                      ),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String?>(
                            initialValue: store.suppliers.any((s) => s.id == _supplierId) ? _supplierId : null,
                            decoration: const InputDecoration(labelText: 'Supplier *'),
                            items: store.suppliers
                                .map((s) => DropdownMenuItem<String?>(value: s.id, child: Text(s.name)))
                                .toList(),
                            onChanged: widget.sourceBill != null
                                ? null
                                : (val) => setState(() {
                                      _supplierId = val;
                                      _billId = null;
                                    }),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String?>(
                            initialValue: eligibleBills.any((b) => b.id == _billId) ? _billId : null,
                            decoration: const InputDecoration(labelText: 'Referenced Purchase Bill'),
                            items: [
                              const DropdownMenuItem<String?>(value: null, child: Text('Standalone Vendor Credit')),
                              ...eligibleBills.map(
                                (b) => DropdownMenuItem<String?>(
                                  value: b.id,
                                  child: Text('${b.billNumber} (${CurrencyFormatter.formatBHD(b.totalAmount)})'),
                                ),
                              ),
                            ],
                            onChanged: widget.sourceBill != null
                                ? null
                                : (val) => setState(() => _billId = val),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _reasonCtrl,
                      decoration: const InputDecoration(labelText: 'Credit Reason'),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Credited Items', style: AppTypography.cardHeading),
                        OutlinedButton.icon(
                          onPressed: () => setState(() => _lines.add(_VcLineDraft())),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Line'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ..._lines.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final l = entry.value;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: TextField(
                                controller: l.descCtrl,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(labelText: 'Item / Return Description'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 75,
                              child: TextField(
                                controller: l.qtyCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(labelText: 'Qty'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 110,
                              child: TextField(
                                controller: l.costCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(labelText: 'Unit Cost'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 110,
                              child: DropdownButtonFormField<String>(
                                initialValue: l.vatTreatment,
                                decoration: const InputDecoration(labelText: 'VAT'),
                                items: const [
                                  DropdownMenuItem(value: 'standard', child: Text('10% VAT')),
                                  DropdownMenuItem(value: 'zero', child: Text('0%')),
                                ],
                                onChanged: (v) => setState(() => l.vatTreatment = v ?? 'standard'),
                              ),
                            ),
                            if (_lines.length > 1)
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                                onPressed: () => setState(() {
                                  l.dispose();
                                  _lines.removeAt(idx);
                                }),
                              ),
                          ],
                        ),
                      );
                    }),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Return product units from physical inventory (Logs PURCHASE_RETURN & credits 1300)'),
                      value: _reduceStock,
                      onChanged: (v) => setState(() => _reduceStock = v ?? false),
                    ),
                    if (_billId != null)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Automatically apply credit against linked unpaid purchase bill'),
                        value: _applyToBill,
                        onChanged: (v) => setState(() => _applyToBill = v ?? true),
                      ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _notesCtrl,
                      decoration: const InputDecoration(labelText: 'Notes (Optional)'),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('GL Posting Preview', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                              const SizedBox(height: 6),
                              Text('Dr 2010 Accounts Payable: ${CurrencyFormatter.formatBHD(_grandTotal)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, fontWeight: FontWeight.bold, color: AppColors.primaryAccent)),
                              Text('Cr ${_reduceStock ? "1300 Inventory" : "5010 Cost / Expense"}: ${CurrencyFormatter.formatBHD(_subtotal)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
                              Text('Cr 2110 Input VAT (10%): ${CurrencyFormatter.formatBHD(_taxTotal)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
                            ],
                          ),
                          Text(
                            'Total Credit: ${CurrencyFormatter.formatBHD(_grandTotal)}',
                            style: AppTypography.sectionHeading.copyWith(fontSize: 16, color: AppColors.primaryAccent),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              decoration: const BoxDecoration(
                color: AppColors.surfaceSubtle,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _submitting ? null : _submit,
                    icon: _submitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check, size: 16),
                    label: const Text('Record Vendor Credit'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
