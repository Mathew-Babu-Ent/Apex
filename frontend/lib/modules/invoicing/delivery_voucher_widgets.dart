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

/// Exports a strictly price-redacted Delivery Note Packing Slip PDF.
Future<void> exportDeliveryNotePdf(BuildContext context, DeliveryNoteModel dn) async {
  final scope = ApexScope.of(context);
  final company = scope.authService.currentCompany;
  final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

  final pdfBytes = ReceiptPdfHelper.buildDeliveryNotePdf(
    companyName: company?.name ?? 'Apex Business',
    crNumber: company?.crNumber,
    dnNumber: dn.dnNumber,
    deliveryDateStr: DateFormat('yyyy-MM-dd').format(dn.deliveryDate),
    customerName: dn.customerName,
    invoiceNumber: dn.invoiceNumber,
    shippingAddress: dn.shippingAddress,
    driverName: dn.driverName,
    vehicleNumber: dn.vehicleNumber,
    notes: dn.notes,
    items: dn.items
        .map((i) => (
              description: i.description,
              specifications: i.specifications,
              orderedQty: i.orderedQty,
              dispatchedQty: i.dispatchedQty,
            ))
        .toList(),
  );

  final savedPath = await PlatformHelper.saveFileToDirectory(
    folder,
    'DeliveryNote_${dn.dnNumber}.pdf',
    pdfBytes,
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        savedPath.isNotEmpty
            ? 'Delivery Note PDF exported (prices redacted): $savedPath'
            : 'Generated Delivery Note PDF (${pdfBytes.length} bytes).',
      ),
      backgroundColor: AppColors.primaryAccent,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Exports a standardized Official Receipt Voucher PDF (`RV-*`) with signature lines.
Future<void> exportReceiptVoucherPdf(BuildContext context, ReceiptVoucherModel rv) async {
  final scope = ApexScope.of(context);
  final company = scope.authService.currentCompany;
  final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

  final pdfBytes = ReceiptPdfHelper.buildVoucherPdf(
    companyName: company?.name ?? 'Apex Business',
    crNumber: company?.crNumber,
    vatNumber: company?.vatNumber,
    isReceiptVoucher: true,
    voucherNumber: rv.voucherNumber,
    dateStr: DateFormat('yyyy-MM-dd').format(rv.issueDate),
    partyLabel: rv.receivedFrom ?? rv.customerName,
    paymentMethod: rv.paymentMethod,
    amount: rv.amount,
    cashAmount: rv.cashAmount,
    bankAmount: rv.bankAmount,
    linkedDocNumber: rv.invoiceNumber,
    reference: rv.reference,
    journalEntryNumber: rv.journalEntryNumber,
    notes: rv.notes,
    status: rv.status,
  );

  final savedPath = await PlatformHelper.saveFileToDirectory(
    folder,
    'ReceiptVoucher_${rv.voucherNumber}.pdf',
    pdfBytes,
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        savedPath.isNotEmpty
            ? 'Receipt Voucher PDF exported: $savedPath'
            : 'Generated Receipt Voucher PDF (${pdfBytes.length} bytes).',
      ),
      backgroundColor: AppColors.primaryAccent,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Modal dialog for generating a price-redacted Warehouse Delivery Note (from an Invoice or standalone).
class CreateDeliveryNoteModal extends StatefulWidget {
  final InvoiceModel? sourceInvoice;
  final ValueChanged<DeliveryNoteModel> onCreated;

  const CreateDeliveryNoteModal({
    super.key,
    this.sourceInvoice,
    required this.onCreated,
  });

  @override
  State<CreateDeliveryNoteModal> createState() => _CreateDeliveryNoteModalState();
}

class _DnLineDraft {
  final String? productId;
  final TextEditingController descriptionCtrl;
  final TextEditingController specsCtrl;
  final TextEditingController orderedCtrl;
  final TextEditingController dispatchedCtrl;

  _DnLineDraft({
    this.productId,
    String description = '',
    String specs = '',
    String ordered = '1',
    String dispatched = '1',
  })  : descriptionCtrl = TextEditingController(text: description),
        specsCtrl = TextEditingController(text: specs),
        orderedCtrl = TextEditingController(text: ordered),
        dispatchedCtrl = TextEditingController(text: dispatched);

  void dispose() {
    descriptionCtrl.dispose();
    specsCtrl.dispose();
    orderedCtrl.dispose();
    dispatchedCtrl.dispose();
  }
}

class _CreateDeliveryNoteModalState extends State<CreateDeliveryNoteModal> {
  String? _invoiceId;
  String? _customerId;
  final _addressCtrl = TextEditingController();
  final _driverCtrl = TextEditingController();
  final _vehicleCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final List<_DnLineDraft> _lines = [];
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final inv = widget.sourceInvoice;
    if (inv != null) {
      _invoiceId = inv.id;
      _customerId = inv.customerId;
      for (final l in inv.lines) {
        _lines.add(_DnLineDraft(
          productId: l.productId,
          description: l.description,
          specs: l.specifications ?? '',
          ordered: l.quantity.toString(),
          dispatched: l.quantity.toString(),
        ));
      }
    }
    if (_lines.isEmpty) {
      _lines.add(_DnLineDraft());
    }
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _driverCtrl.dispose();
    _vehicleCtrl.dispose();
    _notesCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final store = ApexScope.of(context).apexStore;
    final validLines = _lines
        .where((l) => l.descriptionCtrl.text.trim().isNotEmpty && (double.tryParse(l.orderedCtrl.text) ?? 0) > 0)
        .toList();
    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one item with ordered quantity > 0.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    final res = await store.createDeliveryNote({
      if (_invoiceId != null) 'invoiceId': _invoiceId,
      if (_customerId != null) 'customerId': _customerId,
      if (_addressCtrl.text.trim().isNotEmpty) 'shippingAddress': _addressCtrl.text.trim(),
      if (_driverCtrl.text.trim().isNotEmpty) 'driverName': _driverCtrl.text.trim(),
      if (_vehicleCtrl.text.trim().isNotEmpty) 'vehicleNumber': _vehicleCtrl.text.trim(),
      if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
      'items': validLines
          .map((l) => {
                if (l.productId != null) 'productId': l.productId,
                'description': l.descriptionCtrl.text.trim(),
                if (l.specsCtrl.text.trim().isNotEmpty) 'specifications': l.specsCtrl.text.trim(),
                'orderedQty': double.tryParse(l.orderedCtrl.text) ?? 1.0,
                'dispatchedQty': double.tryParse(l.dispatchedCtrl.text) ?? 1.0,
              })
          .toList(),
    });
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (res.success && res.deliveryNote != null) {
      Navigator.pop(context);
      widget.onCreated(res.deliveryNote!);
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

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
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
                      const Icon(Icons.local_shipping_outlined, color: AppColors.primaryAccent),
                      const SizedBox(width: 10),
                      Text(
                        widget.sourceInvoice != null
                            ? 'Dispatch Delivery Note (${widget.sourceInvoice!.invoiceNumber})'
                            : 'Issue Warehouse Delivery Note',
                        style: AppTypography.sectionHeading,
                      ),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Zero pricing or tax disclosure: warehouse & driver copy only.',
                style: AppTypography.metadata,
              ),
              const Divider(height: 18),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String?>(
                              initialValue: _customerId,
                              decoration: const InputDecoration(labelText: 'Customer / Recipient'),
                              items: [
                                const DropdownMenuItem<String?>(value: null, child: Text('Walk-in Customer')),
                                ...store.customers.map(
                                  (c) => DropdownMenuItem<String?>(
                                    value: c.id,
                                    child: Text(c.name, overflow: TextOverflow.ellipsis),
                                  ),
                                ),
                              ],
                              onChanged: (v) => setState(() => _customerId = v),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _addressCtrl,
                              decoration: const InputDecoration(labelText: 'Shipping Address'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _driverCtrl,
                              decoration: const InputDecoration(labelText: 'Driver Name'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _vehicleCtrl,
                              decoration: const InputDecoration(labelText: 'Vehicle / Plate #'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Packing Items (Quantities Only)', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                          TextButton.icon(
                            onPressed: () => setState(() => _lines.add(_DnLineDraft())),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add Packing Row'),
                          ),
                        ],
                      ),
                      ..._lines.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final line = entry.value;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    flex: 4,
                                    child: TextField(
                                      controller: line.descriptionCtrl,
                                      decoration: const InputDecoration(labelText: 'Item Description *', isDense: true),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: line.orderedCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Ordered', isDense: true),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: line.dispatchedCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Dispatched', isDense: true),
                                    ),
                                  ),
                                  if (_lines.length > 1)
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                                      onPressed: () => setState(() {
                                        final r = _lines.removeAt(idx);
                                        r.dispose();
                                      }),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: line.specsCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Serial Numbers / Specs (Price-Free)',
                                  isDense: true,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _notesCtrl,
                        decoration: const InputDecoration(labelText: 'Handling / Warehouse Notes'),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _isSubmitting ? null : _submit,
                    icon: _isSubmitting
                        ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.local_shipping_outlined, size: 16),
                    label: const Text('Issue Delivery Note'),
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

/// Detail modal for inspecting a Delivery Note, advancing dispatch status, or exporting PDF.
Future<void> showDeliveryNoteDetailsDialog(BuildContext context, DeliveryNoteModel dn) async {
  final store = ApexScope.of(context).apexStore;
  final receiverCtrl = TextEditingController();

  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(dn.dnNumber),
          StatusBadge.fromStatus(dn.displayStatus),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Recipient: ${dn.customerName}', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
              if (dn.invoiceNumber != null)
                Text('Linked Invoice: ${dn.invoiceNumber}', style: AppTypography.metadata),
              if (dn.shippingAddress != null)
                Text('Shipping Address: ${dn.shippingAddress}', style: AppTypography.metadata),
              if (dn.driverName != null || dn.vehicleNumber != null)
                Text('Driver: ${dn.driverName ?? "-"}  •  Vehicle: ${dn.vehicleNumber ?? "-"}', style: AppTypography.metadata),
              const Divider(height: 18),
              Text('Packing Checklist (No Prices)', style: AppTypography.tableHeader),
              const SizedBox(height: 8),
              ...dn.items.map((it) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(it.description, style: AppTypography.bodyMedium),
                              if (it.specifications != null && it.specifications!.isNotEmpty)
                                Text(it.specifications!, style: AppTypography.metadata),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Ord ${it.orderedQty.toStringAsFixed(0)} / Disp ${it.dispatchedQty.toStringAsFixed(0)}',
                          style: AppTypography.financialTableAmount,
                        ),
                      ],
                    ),
                  )),
              if (dn.status == 'PENDING' || dn.status == 'DISPATCHED') ...[
                const Divider(height: 18),
                TextField(
                  controller: receiverCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Signed / Received By Name (for Delivered confirmation)',
                    isDense: true,
                  ),
                ),
              ] else if (dn.receivedByName != null) ...[
                const Divider(height: 18),
                Text('Signed by: ${dn.receivedByName}', style: AppTypography.metadata),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        OutlinedButton.icon(
          onPressed: () => exportDeliveryNotePdf(context, dn),
          icon: const Icon(Icons.picture_as_pdf_outlined, size: 15),
          label: const Text('Packing Slip PDF'),
        ),
        if (dn.status == 'PENDING')
          OutlinedButton(
            onPressed: () async {
              final res = await store.updateDeliveryNoteStatus(dn.id, 'DISPATCHED');
              if (context.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
              }
            },
            child: const Text('Mark Dispatched'),
          ),
        if (dn.status == 'PENDING' || dn.status == 'DISPATCHED')
          ElevatedButton(
            onPressed: () async {
              final res = await store.updateDeliveryNoteStatus(
                dn.id,
                'DELIVERED',
                receivedByName: receiverCtrl.text,
              );
              if (context.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res.message),
                    backgroundColor: res.success ? AppColors.success : AppColors.danger,
                  ),
                );
              }
            },
            child: const Text('Confirm Delivered'),
          ),
      ],
    ),
  );
  receiverCtrl.dispose();
}

/// Modal dialog for issuing an official Receipt Voucher (`RV-YYYY-XXXX`).
class CreateReceiptVoucherModal extends StatefulWidget {
  final InvoiceModel? initialInvoice;
  final VoidCallback onCreated;

  const CreateReceiptVoucherModal({super.key, this.initialInvoice, required this.onCreated});

  @override
  State<CreateReceiptVoucherModal> createState() => _CreateReceiptVoucherModalState();
}

class _CreateReceiptVoucherModalState extends State<CreateReceiptVoucherModal> {
  String? _customerId;
  String? _invoiceId;
  String _paymentMethod = 'BANK';
  final _amountCtrl = TextEditingController();
  final _receivedFromCtrl = TextEditingController();
  final _referenceCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final inv = widget.initialInvoice;
    if (inv != null) {
      _invoiceId = inv.id;
      _customerId = inv.customerId;
      _receivedFromCtrl.text = inv.customerName;
      _amountCtrl.text = inv.balanceDue.toStringAsFixed(3);
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _receivedFromCtrl.dispose();
    _referenceCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final store = ApexScope.of(context).apexStore;
    final amt = double.tryParse(_amountCtrl.text) ?? 0.0;
    if (amt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid receipt amount > 0 BHD.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    final res = await store.createReceiptVoucher({
      if (_customerId != null) 'customerId': _customerId,
      if (_invoiceId != null) 'invoiceId': _invoiceId,
      'paymentMethod': _paymentMethod,
      'amount': amt,
      if (_receivedFromCtrl.text.trim().isNotEmpty) 'receivedFrom': _receivedFromCtrl.text.trim(),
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
    final openInvoices = store.invoices
        .where((i) => i.invoiceType == 'SALES' && i.balanceDue > 0.001 && i.status != 'Cancelled')
        .toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: SizedBox(
        width: 500,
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
                      const Icon(Icons.receipt_outlined, color: AppColors.success),
                      const SizedBox(width: 10),
                      Text('Issue Receipt Voucher (RV)', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Posts Dr Cash/Bank (1010/1020) and Cr Accounts Receivable (1200) to the General Ledger.',
                style: AppTypography.metadata,
              ),
              const Divider(height: 18),
              DropdownButtonFormField<String?>(
                initialValue: _invoiceId,
                decoration: const InputDecoration(labelText: 'Settle Open Invoice (Optional)'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Standalone Receipt on Customer Account')),
                  ...openInvoices.map(
                    (inv) => DropdownMenuItem<String?>(
                      value: inv.id,
                      child: Text(
                        '${inv.invoiceNumber} - ${inv.customerName} (Due ${inv.balanceDue.toStringAsFixed(3)})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (v) {
                  setState(() {
                    _invoiceId = v;
                    if (v != null) {
                      final inv = openInvoices.where((i) => i.id == v).firstOrNull;
                      if (inv != null) {
                        _customerId = inv.customerId;
                        _receivedFromCtrl.text = inv.customerName;
                        _amountCtrl.text = inv.balanceDue.toStringAsFixed(3);
                      }
                    }
                  });
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _customerId,
                decoration: const InputDecoration(labelText: 'Customer'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Walk-in / General')),
                  ...store.customers.map(
                    (c) => DropdownMenuItem<String?>(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
                  ),
                ],
                onChanged: (v) => setState(() => _customerId = v),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _paymentMethod,
                      decoration: const InputDecoration(labelText: 'Deposit Into'),
                      items: const [
                        DropdownMenuItem(value: 'BANK', child: Text('Bank / BenefitPay (1020)')),
                        DropdownMenuItem(value: 'CASH', child: Text('Cash on Hand (1010)')),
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
                      decoration: const InputDecoration(labelText: 'Amount Received (BHD) *'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _receivedFromCtrl,
                      decoration: const InputDecoration(labelText: 'Received From (Printed Name)'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _referenceCtrl,
                      decoration: const InputDecoration(labelText: 'Cheque / Wire Ref #'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notesCtrl,
                decoration: const InputDecoration(labelText: 'Narration / Particulars'),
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
                    label: const Text('Post Receipt Voucher'),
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

/// Smart View section for Warehouse Delivery Notes (zero price columns).
class DeliveryNotesSection extends StatelessWidget {
  final List<DeliveryNoteModel> deliveryNotes;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final DateTimeRange? dateRange;
  final ValueChanged<DateTimeRange?>? onDateRangeChanged;
  final VoidCallback onCreateDeliveryNote;

  const DeliveryNotesSection({
    super.key,
    required this.deliveryNotes,
    required this.searchQuery,
    required this.onSearchChanged,
    this.dateRange,
    this.onDateRangeChanged,
    required this.onCreateDeliveryNote,
  });

  @override
  Widget build(BuildContext context) {
    final q = searchQuery.trim().toLowerCase();
    final filtered = deliveryNotes.where((d) {
      if (!matchesDateRange(d.deliveryDate, dateRange)) return false;
      if (q.isEmpty) return true;
      return d.dnNumber.toLowerCase().contains(q) ||
          d.customerName.toLowerCase().contains(q) ||
          (d.driverName ?? '').toLowerCase().contains(q);
    }).toList();

    final pending = filtered.where((d) => d.status == 'PENDING').length;
    final dispatched = filtered.where((d) => d.status == 'DISPATCHED').length;
    final delivered = filtered.where((d) => d.status == 'DELIVERED').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: onSearchChanged,
                decoration: const InputDecoration(
                  hintText: 'Search delivery notes by DN #, customer, driver...',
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
            _kpiBox('Pending Dispatch', '$pending slips', Icons.pending_actions_outlined, AppColors.warning),
            const SizedBox(width: 14),
            _kpiBox('In Transit', '$dispatched out', Icons.local_shipping_outlined, AppColors.primaryAccent),
            const SizedBox(width: 14),
            _kpiBox('Delivered', '$delivered signed', Icons.verified_outlined, AppColors.success),
          ],
        ),
        const SizedBox(height: 20),
        AppCard(
          title: 'Warehouse Delivery Notes (Price-Redacted)',
          subtitle: 'Physical dispatch packing checklists with zero price or margin disclosure',
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                  child: Center(
                    child: Column(
                      children: [
                        Text('No Delivery Notes generated yet.', style: AppTypography.cardHeading),
                        const SizedBox(height: 6),
                        Text('Generate delivery slips from any Invoice or dispatch manually.', style: AppTypography.bodySecondary),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: onCreateDeliveryNote,
                          icon: const Icon(Icons.local_shipping_outlined, size: 16),
                          label: const Text('Issue Delivery Note'),
                        ),
                      ],
                    ),
                  ),
                )
              : Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.4),
                    1: FlexColumnWidth(1.4),
                    2: FlexColumnWidth(2.1),
                    3: FlexColumnWidth(1.6),
                    4: FlexColumnWidth(1.2),
                    5: FlexColumnWidth(1.6),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('DN #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Invoice Ref', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Customer', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Driver / Vehicle', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((dn) => TableRow(
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: InkWell(
                                onTap: () => showDeliveryNoteDetailsDialog(context, dn),
                                child: Text(dn.dnNumber, style: const TextStyle(color: AppColors.primaryAccent, fontWeight: FontWeight.w700, fontSize: 12.5)),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(dn.invoiceNumber ?? 'Standalone', style: AppTypography.metadata),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(dn.customerName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(dn.driverName ?? dn.vehicleNumber ?? '—', style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Center(child: StatusBadge.fromStatus(dn.displayStatus)),
                            ),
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
                                    icon: const Icon(Icons.visibility_outlined, size: 16, color: AppColors.secondaryText),
                                    tooltip: 'View & Confirm Delivery',
                                    onPressed: () => showDeliveryNoteDetailsDialog(context, dn),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16, color: AppColors.secondaryText),
                                    tooltip: 'Export Packing Slip PDF',
                                    onPressed: () => exportDeliveryNotePdf(context, dn),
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

/// Smart View section for Receipt Vouchers (`RV-YYYY-XXXX`).
class ReceiptVouchersSection extends StatelessWidget {
  final List<ReceiptVoucherModel> vouchers;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final DateTimeRange? dateRange;
  final ValueChanged<DateTimeRange?>? onDateRangeChanged;
  final VoidCallback onCreateVoucher;

  const ReceiptVouchersSection({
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
          v.customerName.toLowerCase().contains(q) ||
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
                  hintText: 'Search receipt vouchers by RV #, customer, cheque/wire ref...',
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
            _kpiBox('Total Receipted', CurrencyFormatter.formatBHD(postedTotal), Icons.receipt_outlined, AppColors.success),
            const SizedBox(width: 14),
            _kpiBox('Cash Inflow (1010)', CurrencyFormatter.formatBHD(cashTotal), Icons.payments_outlined, AppColors.primaryAccent),
            const SizedBox(width: 14),
            _kpiBox('Bank Inflow (1020)', CurrencyFormatter.formatBHD(bankTotal), Icons.account_balance_outlined, AppColors.secondaryText),
          ],
        ),
        const SizedBox(height: 20),
        AppCard(
          title: 'Official Receipt Vouchers (RV)',
          subtitle: 'Incoming customer collections posting Dr Cash/Bank -> Cr Accounts Receivable (1200)',
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                  child: Center(
                    child: Column(
                      children: [
                        Text('No Receipt Vouchers issued yet.', style: AppTypography.cardHeading),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: onCreateVoucher,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Issue Receipt Voucher'),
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
                        Padding(padding: const EdgeInsets.all(12), child: Text('RV #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Received From', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Invoice / Ref', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Method', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Amount (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((rv) => TableRow(
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                          children: [
                            Padding(padding: const EdgeInsets.all(12), child: Text(rv.voucherNumber, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                            Padding(padding: const EdgeInsets.all(12), child: Text(rv.receivedFrom ?? rv.customerName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis)),
                            Padding(padding: const EdgeInsets.all(12), child: Text(rv.invoiceNumber ?? rv.reference ?? 'On Account', style: AppTypography.metadata, overflow: TextOverflow.ellipsis)),
                            Padding(padding: const EdgeInsets.all(12), child: Text(rv.paymentMethod, style: AppTypography.metadata)),
                            Padding(padding: const EdgeInsets.all(12), child: Text(CurrencyFormatter.formatBHD(rv.amount, includeSymbol: false), textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                            Padding(padding: const EdgeInsets.all(12), child: Center(child: StatusBadge.fromStatus(rv.displayStatus))),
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
                                    tooltip: 'Export Official RV PDF',
                                    onPressed: () => exportReceiptVoucherPdf(context, rv),
                                  ),
                                  if (!rv.isVoid)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      icon: const Icon(Icons.block, size: 16, color: AppColors.danger),
                                      tooltip: 'Void Voucher (Reverses GL)',
                                      onPressed: () async {
                                        final res = await store.voidReceiptVoucher(rv.id);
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

Widget _kpiBox(String title, String val, IconData icon, Color color) {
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
