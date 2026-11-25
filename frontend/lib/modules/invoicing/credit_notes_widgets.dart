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
import '../../core/widgets/status_badge.dart';

/// Exports an NBR-compliant Tax Credit Note PDF using the shared 5-family template engine.
Future<void> exportCreditNotePdf(BuildContext context, CreditNoteModel cn) async {
  final scope = ApexScope.of(context);
  final company = scope.authService.currentCompany;
  final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

  final lines = cn.items.isNotEmpty
      ? cn.items
      : [
          CreditNoteItemModel(
            description: cn.reason ?? 'Tax Invoice Credit Adjustment',
            quantity: 1,
            unitPrice: cn.subtotal,
            taxRate: cn.taxAmount > 0 ? 0.10 : 0.0,
          ),
        ];

  final reasonHeader = [
    if (cn.invoiceNumber != null && cn.invoiceNumber!.isNotEmpty)
      'Original Tax Invoice Ref: ${cn.invoiceNumber}',
    if (cn.reason != null && cn.reason!.trim().isNotEmpty) 'Reason: ${cn.reason!.trim()}',
    if (cn.notes != null && cn.notes!.trim().isNotEmpty) cn.notes!.trim(),
  ].join(' | ');

  final pdfBytes = ReceiptPdfHelper.buildReceiptPdf(
    companyName: company?.name ?? 'Apex Business',
    crNumber: company?.crNumber,
    vatNumber: company?.vatNumber,
    documentTitle: 'TAX CREDIT NOTE',
    documentNumber: cn.creditNoteNumber,
    dateStr: DateFormat('yyyy-MM-dd').format(cn.issueDate),
    partyLabel: cn.customerName,
    paymentMethod: cn.displayStatus.toUpperCase(),
    lines: lines
        .map((l) => PdfReceiptLine(
              description: l.specifications != null && l.specifications!.trim().isNotEmpty
                  ? '${l.description} [${l.specifications!.trim()}]'
                  : l.description,
              quantity: l.quantity,
              unitPrice: l.unitPrice,
              lineTotal: l.totalAmount,
            ))
        .toList(),
    subtotal: cn.subtotal,
    taxTotal: cn.taxAmount,
    total: cn.totalAmount,
    notes: reasonHeader.isNotEmpty ? reasonHeader : null,
    templateFamily: cn.templateFamily,
  );

  final savedPath = await PlatformHelper.saveFileToDirectory(
    folder,
    '${cn.creditNoteNumber}.pdf',
    pdfBytes,
  );
  await PlatformHelper.writeTempAttachmentAndOpen('${cn.creditNoteNumber}.pdf', pdfBytes);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text('Credit Note PDF saved & opened: $savedPath'),
      backgroundColor: AppColors.success,
    ),
  );
}

/// Dialog to apply remaining Credit Note balance onto an unpaid Invoice.
Future<void> showApplyCreditNoteDialog(BuildContext context, CreditNoteModel cn) async {
  final store = ApexScope.of(context).apexStore;
  final eligibleInvoices = store.invoices.where((inv) {
    if (inv.invoiceType != 'SALES' || inv.isReadOnlyEntry) return false;
    if (inv.status == 'Cancelled' || inv.balanceDue <= 0.001) return false;
    if (cn.customerId != null && inv.customerId != null && cn.customerId != inv.customerId) {
      return false;
    }
    return true;
  }).toList();

  if (eligibleInvoices.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('No eligible unpaid customer invoices found to apply this credit.'),
        backgroundColor: AppColors.warning,
      ),
    );
    return;
  }

  InvoiceModel targetInvoice = eligibleInvoices.firstWhere(
    (i) => i.id == cn.invoiceId,
    orElse: () => eligibleInvoices.first,
  );
  final maxAmt = cn.remainingCredit < targetInvoice.balanceDue
      ? cn.remainingCredit
      : targetInvoice.balanceDue;
  final amtCtrl = TextEditingController(text: maxAmt.toStringAsFixed(3));

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        title: Text('Apply Credit Note ${cn.creditNoteNumber}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Available Unapplied Credit: ${CurrencyFormatter.formatBHD(cn.remainingCredit)}',
                style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<InvoiceModel>(
                initialValue: targetInvoice,
                decoration: const InputDecoration(labelText: 'Target Open Invoice'),
                items: eligibleInvoices
                    .map((inv) => DropdownMenuItem(
                          value: inv,
                          child: Text('${inv.invoiceNumber} • Due: ${CurrencyFormatter.formatBHD(inv.balanceDue)}'),
                        ))
                    .toList(),
                onChanged: (inv) {
                  if (inv == null) return;
                  setModalState(() {
                    targetInvoice = inv;
                    final m = cn.remainingCredit < inv.balanceDue ? cn.remainingCredit : inv.balanceDue;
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
  final res = await store.applyCreditNote(cn.id, targetInvoice.id, amount);
  if (!context.mounted) return;
  if (res.success) SystemSound.play(SystemSoundType.click);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res.message),
      backgroundColor: res.success ? AppColors.success : AppColors.danger,
    ),
  );
}

/// Dialog to disburse a Cash/Bank customer refund for remaining Credit Note balance.
Future<void> showRefundCreditNoteDialog(BuildContext context, CreditNoteModel cn) async {
  final store = ApexScope.of(context).apexStore;
  final amtCtrl = TextEditingController(text: cn.remainingCredit.toStringAsFixed(3));
  final cashCtrl = TextEditingController(text: (cn.remainingCredit / 2).toStringAsFixed(3));
  final bankCtrl = TextEditingController(text: (cn.remainingCredit - (cn.remainingCredit / 2)).toStringAsFixed(3));
  final notesCtrl = TextEditingController();
  String paymentMethod = 'BANK';

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        title: Text('Customer Refund: ${cn.creditNoteNumber}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Refundable Credit Balance: ${CurrencyFormatter.formatBHD(cn.remainingCredit)}',
                style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: paymentMethod,
                decoration: const InputDecoration(labelText: 'Refund Source Account'),
                items: const [
                  DropdownMenuItem(value: 'BANK', child: Text('Bank Account / BenefitPay (1020)')),
                  DropdownMenuItem(value: 'CASH', child: Text('Cash on Hand (1010)')),
                  DropdownMenuItem(value: 'SPLIT', child: Text('Split Payout (Cash + Bank)')),
                ],
                onChanged: (v) => setModalState(() => paymentMethod = v ?? 'BANK'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Refund Amount (BHD)'),
                onChanged: (val) {
                  final tot = double.tryParse(val) ?? 0.0;
                  if (paymentMethod == 'SPLIT') {
                    setModalState(() {
                      cashCtrl.text = (tot / 2).toStringAsFixed(3);
                      bankCtrl.text = (tot - (tot / 2)).toStringAsFixed(3);
                    });
                  }
                },
              ),
              if (paymentMethod == 'SPLIT') ...[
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
                decoration: const InputDecoration(labelText: 'Refund Reference / Note (Optional)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryAccent),
            child: const Text('Issue Refund'),
          ),
        ],
      ),
    ),
  );

  if (confirmed != true || !context.mounted) return;
  final amount = double.tryParse(amtCtrl.text) ?? 0.0;
  final res = await store.refundCreditNote(cn.id, {
    'amount': amount,
    'paymentMethod': paymentMethod,
    if (paymentMethod == 'SPLIT') 'cashAmount': double.tryParse(cashCtrl.text) ?? 0.0,
    if (paymentMethod == 'SPLIT') 'bankAmount': double.tryParse(bankCtrl.text) ?? 0.0,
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

/// Dialog to void an unapplied Credit Note with reversing journal entry.
Future<void> showVoidCreditNoteDialog(BuildContext context, CreditNoteModel cn) async {
  final store = ApexScope.of(context).apexStore;
  final reasonCtrl = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Void Credit Note ${cn.creditNoteNumber}?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Voiding posts a balanced reversing entry restoring AR (1200), Revenue (4010), Output VAT (2100), and deducts any restocked inventory.',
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
          child: const Text('Void Credit Note'),
        ),
      ],
    ),
  );

  if (confirmed != true || !context.mounted) return;
  final res = await store.voidCreditNote(cn.id, reason: reasonCtrl.text);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res.message),
      backgroundColor: res.success ? AppColors.success : AppColors.danger,
    ),
  );
}

/// Modal to issue a Tax Credit Note (standalone OR derived directly from an existing Tax Invoice).
class CreateCreditNoteModal extends StatefulWidget {
  final InvoiceModel? sourceInvoice;

  const CreateCreditNoteModal({super.key, this.sourceInvoice});

  @override
  State<CreateCreditNoteModal> createState() => _CreateCreditNoteModalState();
}

class _CnLineDraft {
  String? productId;
  final TextEditingController descCtrl;
  final TextEditingController specsCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;
  String vatTreatment;
  bool showSpecs;

  _CnLineDraft({
    this.productId,
    String description = '',
    String specifications = '',
    String qty = '1',
    String price = '0.000',
    this.vatTreatment = 'standard',
    this.showSpecs = false,
  })  : descCtrl = TextEditingController(text: description),
        specsCtrl = TextEditingController(text: specifications),
        qtyCtrl = TextEditingController(text: qty),
        priceCtrl = TextEditingController(text: price);

  double get quantity => double.tryParse(qtyCtrl.text) ?? 0.0;
  double get unitPrice => double.tryParse(priceCtrl.text) ?? 0.0;
  double get netAmount => quantity * unitPrice;
  double get vatAmount => vatTreatment == 'standard' ? netAmount * 0.10 : 0.0;
  double get lineTotal => netAmount + vatAmount;

  void dispose() {
    descCtrl.dispose();
    specsCtrl.dispose();
    qtyCtrl.dispose();
    priceCtrl.dispose();
  }
}

class _CreateCreditNoteModalState extends State<CreateCreditNoteModal> {
  String? _customerId;
  String? _invoiceId;
  final _reasonCtrl = TextEditingController(text: 'Returned merchandise / Overbilling adjustment');
  final _notesCtrl = TextEditingController();
  String _templateFamily = 'APEX_MODERN';
  bool _restockItems = false;
  bool _applyToInvoice = true;
  bool _submitting = false;
  String? _errorText;
  final List<_CnLineDraft> _lines = [];
  bool _hydrated = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hydrated) return;
    _hydrated = true;

    final inv = widget.sourceInvoice;
    if (inv != null) {
      _invoiceId = inv.id;
      _customerId = inv.customerId;
      _templateFamily = inv.templateFamily;
      _applyToInvoice = inv.balanceDue > 0.001;

      if (inv.lines.isNotEmpty) {
        for (final l in inv.lines) {
          _lines.add(_CnLineDraft(
            productId: l.productId,
            description: l.description,
            specifications: l.specifications ?? '',
            qty: l.quantity.toStringAsFixed(l.quantity == l.quantity.roundToDouble() ? 0 : 2),
            price: l.unitPrice.toStringAsFixed(3),
            vatTreatment: l.vatTreatment,
            showSpecs: l.specifications != null && l.specifications!.isNotEmpty,
          ));
        }
      } else {
        _lines.add(_CnLineDraft(
          description: 'Credit adjustment for ${inv.invoiceNumber}',
          qty: '1',
          price: inv.subtotal.toStringAsFixed(3),
          vatTreatment: inv.taxAmount > 0 ? 'standard' : 'zero',
        ));
      }
    } else {
      final custs = ApexScope.of(context).apexStore.customers;
      if (custs.isNotEmpty) _customerId = custs.first.id;
      _lines.add(_CnLineDraft());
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

  double get _subtotal => _lines.fold(0.0, (sum, l) => sum + l.netAmount);
  double get _taxTotal => _lines.fold(0.0, (sum, l) => sum + l.vatAmount);
  double get _grandTotal => _subtotal + _taxTotal;

  Future<void> _submit() async {
    final validLines = _lines.where((l) => l.descCtrl.text.trim().length >= 2 && l.quantity > 0).toList();
    if (validLines.isEmpty || _grandTotal <= 0) {
      setState(() => _errorText = 'Add at least one line item with positive credit value.');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final store = ApexScope.of(context).apexStore;
    final res = await store.createCreditNote({
      if (_invoiceId != null && _invoiceId!.isNotEmpty) 'invoiceId': _invoiceId,
      if (_customerId != null && _customerId!.isNotEmpty) 'customerId': _customerId,
      if (_reasonCtrl.text.trim().isNotEmpty) 'reason': _reasonCtrl.text.trim(),
      if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
      'templateFamily': _templateFamily,
      'restockItems': _restockItems,
      'applyToInvoice': _applyToInvoice,
      'items': validLines
          .map((l) => {
                if (l.productId != null) 'productId': l.productId,
                'description': l.descCtrl.text.trim(),
                if (l.specsCtrl.text.trim().isNotEmpty) 'specifications': l.specsCtrl.text.trim(),
                'quantity': l.quantity,
                'unitPrice': l.unitPrice,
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
    final eligibleInvoices = store.invoices
        .where((i) => i.invoiceType == 'SALES' && !i.isReadOnlyEntry && i.status != 'Cancelled')
        .where((i) => _customerId == null || i.customerId == null || i.customerId == _customerId)
        .toList();

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 820,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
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
                      const Icon(Icons.assignment_return_outlined, color: Colors.white, size: 20),
                      const SizedBox(width: 10),
                      Text(
                        widget.sourceInvoice != null
                            ? 'Issue Tax Credit Note for ${widget.sourceInvoice!.invoiceNumber}'
                            : 'Issue Tax Credit Note',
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
                            initialValue: _customerId,
                            decoration: const InputDecoration(labelText: 'Customer (Optional for Walk-in)'),
                            items: [
                              const DropdownMenuItem<String?>(value: null, child: Text('Walk-in Customer')),
                              ...store.customers.map(
                                (c) => DropdownMenuItem<String?>(value: c.id, child: Text(c.name)),
                              ),
                            ],
                            onChanged: widget.sourceInvoice != null
                                ? null
                                : (val) => setState(() {
                                      _customerId = val;
                                      _invoiceId = null;
                                    }),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String?>(
                            initialValue: eligibleInvoices.any((i) => i.id == _invoiceId) ? _invoiceId : null,
                            decoration: const InputDecoration(labelText: 'Referenced Tax Invoice (NBR Audit)'),
                            items: [
                              const DropdownMenuItem<String?>(value: null, child: Text('Standalone Credit Note')),
                              ...eligibleInvoices.map(
                                (inv) => DropdownMenuItem<String?>(
                                  value: inv.id,
                                  child: Text('${inv.invoiceNumber} (${CurrencyFormatter.formatBHD(inv.totalAmount)})'),
                                ),
                              ),
                            ],
                            onChanged: widget.sourceInvoice != null
                                ? null
                                : (val) => setState(() => _invoiceId = val),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _reasonCtrl,
                            decoration: const InputDecoration(labelText: 'Reason for Credit Note *'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _templateFamily,
                            decoration: const InputDecoration(labelText: 'Template Style'),
                            items: const [
                              DropdownMenuItem(value: 'APEX_MODERN', child: Text('Apex Modern')),
                              DropdownMenuItem(value: 'CLASSIC_EXEC', child: Text('Classic Executive')),
                              DropdownMenuItem(value: 'MINIMAL_STUDIO', child: Text('Minimalist Studio')),
                              DropdownMenuItem(value: 'INDUSTRIAL_COMPACT', child: Text('Industrial Compact')),
                              DropdownMenuItem(value: 'EMERALD_COMMERCIAL', child: Text('Emerald Commercial')),
                            ],
                            onChanged: (v) => setState(() => _templateFamily = v ?? 'APEX_MODERN'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Credited Line Items', style: AppTypography.cardHeading),
                        OutlinedButton.icon(
                          onPressed: () => setState(() => _lines.add(_CnLineDraft())),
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
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: TextField(
                                    controller: l.descCtrl,
                                    onChanged: (_) => setState(() {}),
                                    decoration: const InputDecoration(labelText: 'Item Description'),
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
                                    controller: l.priceCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    onChanged: (_) => setState(() {}),
                                    decoration: const InputDecoration(labelText: 'Unit Price'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 115,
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
                                IconButton(
                                  tooltip: 'Toggle Specs',
                                  icon: Icon(
                                    Icons.settings_outlined,
                                    size: 18,
                                    color: l.showSpecs ? AppColors.primaryAccent : AppColors.secondaryText,
                                  ),
                                  onPressed: () => setState(() => l.showSpecs = !l.showSpecs),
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
                            if (l.showSpecs) ...[
                              const SizedBox(height: 8),
                              TextField(
                                controller: l.specsCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Item Specs / Serial Number Returned',
                                  hintText: 'e.g. Returned S/N: 5CD34907KL (resalable sealed box)',
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Restock returned product items back into inventory (Dr 1300 / Cr 5010 COGS)'),
                      value: _restockItems,
                      onChanged: (v) => setState(() => _restockItems = v ?? false),
                    ),
                    if (_invoiceId != null)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Automatically apply credit against linked unpaid invoice balance'),
                        value: _applyToInvoice,
                        onChanged: (v) => setState(() => _applyToInvoice = v ?? true),
                      ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Internal / Customer Notes (Optional)'),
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
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('GL Reversal Preview', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                                const SizedBox(height: 6),
                                Text(
                                  'Dr 4010 Sales Revenue: ${CurrencyFormatter.formatBHD(_subtotal)}',
                                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                                ),
                                Text(
                                  'Dr 2100 Output VAT (10%): ${CurrencyFormatter.formatBHD(_taxTotal)}',
                                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                                ),
                                Text(
                                  'Cr 1200 Accounts Receivable: ${CurrencyFormatter.formatBHD(_grandTotal)}',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.primaryAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('Subtotal: ${CurrencyFormatter.formatBHD(_subtotal)}', style: AppTypography.metadata),
                              Text('VAT (10%): ${CurrencyFormatter.formatBHD(_taxTotal)}', style: AppTypography.metadata),
                              const SizedBox(height: 4),
                              Text(
                                'Total Credit: ${CurrencyFormatter.formatBHD(_grandTotal)}',
                                style: AppTypography.sectionHeading.copyWith(fontSize: 16, color: AppColors.primaryAccent),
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
                    label: const Text('Issue Tax Credit Note'),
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

/// Option 1 Full-Page View Switch for inspecting, exporting, applying, refunding, or voiding a Tax Credit Note.
class CreditNoteHubView extends StatelessWidget {
  final CreditNoteModel creditNote;
  final VoidCallback onBack;
  final void Function(String invoiceId)? onOpenLinkedInvoice;

  const CreditNoteHubView({
    super.key,
    required this.creditNote,
    required this.onBack,
    this.onOpenLinkedInvoice,
  });

  @override
  Widget build(BuildContext context) {
    final company = ApexScope.of(context).authService.currentCompany;
    final canMutate = ApexScope.of(context).authService.hasPermission('invoicing.edit');

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back to Credit Notes'),
                  ),
                  Text(creditNote.creditNoteNumber, style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                  StatusBadge.fromStatus(creditNote.displayStatus),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (canMutate && creditNote.status != 'VOID' && creditNote.remainingCredit > 0.001) ...[
                    ElevatedButton.icon(
                      onPressed: () => showApplyCreditNoteDialog(context, creditNote),
                      icon: const Icon(Icons.link, size: 16),
                      label: const Text('Apply to Invoice'),
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryAccent),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => showRefundCreditNoteDialog(context, creditNote),
                      icon: const Icon(Icons.payments_outlined, size: 16),
                      label: const Text('Refund Cash/Bank'),
                    ),
                  ],
                  if (canMutate && creditNote.status != 'VOID' && creditNote.appliedAmount <= 0.001) ...[
                    OutlinedButton.icon(
                      onPressed: () => showVoidCreditNoteDialog(context, creditNote),
                      icon: const Icon(Icons.block, size: 16, color: AppColors.danger),
                      label: const Text('Void', style: TextStyle(color: AppColors.danger)),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => exportCreditNotePdf(context, creditNote),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text('Export PDF'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 65,
                child: Container(
                  padding: const EdgeInsets.all(40),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 14, offset: Offset(0, 4))],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                company?.name ?? 'Apex Business',
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'CR: ${company?.crNumber ?? "-"} | VAT TRN: ${company?.vatNumber ?? "-"}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              const Text(
                                'TAX CREDIT NOTE',
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1.2, color: Color(0xFFB91C1C)),
                              ),
                              const Text('إشعار دائن ضريبي', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                              const SizedBox(height: 6),
                              Text(
                                'CN #: ${creditNote.creditNoteNumber}',
                                style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      const Divider(color: Color(0xFFE2E8F0)),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('CREDITED TO CUSTOMER', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF94A3B8))),
                              const SizedBox(height: 4),
                              Text(creditNote.customerName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                              if (creditNote.reason != null && creditNote.reason!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text('Reason: ${creditNote.reason}', style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
                                ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('Issue Date: ${DateFormat('yyyy-MM-dd').format(creditNote.issueDate)}', style: const TextStyle(fontSize: 11.5)),
                              if (creditNote.invoiceNumber != null)
                                Text(
                                  'Original Tax Invoice: ${creditNote.invoiceNumber}',
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppColors.primaryAccent),
                                ),
                              Text(
                                'Stock Restocked: ${creditNote.restockItems ? "Yes (Returned)" : "No"}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: const BoxDecoration(
                                color: Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
                                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                              ),
                              child: const Row(
                                children: [
                                  Expanded(flex: 5, child: Text('CREDITED ITEM & SPECS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF991B1B)))),
                                  SizedBox(width: 60, child: Text('QTY', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF991B1B)))),
                                  SizedBox(width: 90, child: Text('UNIT (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF991B1B)))),
                                  SizedBox(width: 90, child: Text('TOTAL (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF991B1B)))),
                                ],
                              ),
                            ),
                            ...creditNote.items.map((l) => Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9)))),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        flex: 5,
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(l.description, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                            if (l.specifications != null && l.specifications!.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(top: 3),
                                                child: Text(l.specifications!, style: const TextStyle(fontSize: 10, color: Color(0xFF475569))),
                                              ),
                                          ],
                                        ),
                                      ),
                                      SizedBox(width: 60, child: Text(l.quantity.toStringAsFixed(l.quantity == l.quantity.roundToDouble() ? 0 : 2), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                                      SizedBox(width: 90, child: Text(CurrencyFormatter.formatBHD(l.unitPrice, includeSymbol: false), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                                      SizedBox(width: 90, child: Text(CurrencyFormatter.formatBHD(l.totalAmount, includeSymbol: false), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
                                    ],
                                  ),
                                )),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            width: 280,
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: const Color(0xFFFECACA)),
                              ),
                              child: Column(
                                children: [
                                  _summaryRow('Subtotal Credited', CurrencyFormatter.formatBHD(creditNote.subtotal)),
                                  const SizedBox(height: 6),
                                  _summaryRow('Output VAT Reversed (10%)', CurrencyFormatter.formatBHD(creditNote.taxAmount)),
                                  const Divider(height: 14),
                                  _summaryRow('Total Credit Note', CurrencyFormatter.formatBHD(creditNote.totalAmount), bold: true),
                                  const SizedBox(height: 6),
                                  _summaryRow('Applied / Refunded', CurrencyFormatter.formatBHD(creditNote.appliedAmount)),
                                  _summaryRow('Remaining Credit', CurrencyFormatter.formatBHD(creditNote.remainingCredit), bold: true),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                flex: 35,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Credit Allocation Status', style: AppTypography.cardHeading),
                          const SizedBox(height: 12),
                          _summaryRow('Total Credit Issued', CurrencyFormatter.formatBHD(creditNote.totalAmount)),
                          const SizedBox(height: 6),
                          _summaryRow('Applied / Refunded', CurrencyFormatter.formatBHD(creditNote.appliedAmount)),
                          const Divider(height: 14),
                          _summaryRow('Remaining Unapplied Credit', CurrencyFormatter.formatBHD(creditNote.remainingCredit), bold: true),
                          if (creditNote.invoiceId != null && creditNote.invoiceNumber != null && onOpenLinkedInvoice != null) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () => onOpenLinkedInvoice!(creditNote.invoiceId!),
                              icon: const Icon(Icons.open_in_new, size: 15),
                              label: Text('Open Invoice ${creditNote.invoiceNumber}'),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  'GL Double-Entry Reversal',
                                  style: AppTypography.cardHeading,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              StatusBadge.fromStatus('Balanced'),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _glLine('Dr 4010 - Sales Revenue', CurrencyFormatter.formatBHD(creditNote.subtotal), true),
                          const SizedBox(height: 4),
                          _glLine('Dr 2100 - VAT Output (10%)', CurrencyFormatter.formatBHD(creditNote.taxAmount), true),
                          const SizedBox(height: 4),
                          _glLine('Cr 1200 - Accounts Receivable', CurrencyFormatter.formatBHD(creditNote.totalAmount), false),
                          if (creditNote.journalEntryNumber != null) ...[
                            const SizedBox(height: 8),
                            Text('Journal Ref: ${creditNote.journalEntryNumber}', style: AppTypography.metadata),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String val, {bool bold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.normal),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(val, style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.w600)),
      ],
    );
  }

  Widget _glLine(String label, String val, bool isDebit) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              color: isDebit ? AppColors.danger : AppColors.primaryAccent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Text(val, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
