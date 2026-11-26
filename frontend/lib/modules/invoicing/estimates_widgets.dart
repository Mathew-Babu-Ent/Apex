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

/// Exports an Estimate / Quotation PDF using the shared 5-family template engine.
Future<void> exportEstimatePdf(BuildContext context, EstimateModel est) async {
  final scope = ApexScope.of(context);
  final company = scope.authService.currentCompany;
  final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

  final lines = est.items.isNotEmpty
      ? est.items
      : [
          EstimateItemModel(
            description: est.subject ?? 'Commercial Quotation',
            quantity: 1,
            unitPrice: est.subtotal,
            taxRate: est.taxAmount > 0 ? 0.10 : 0.0,
          ),
        ];

  final footerNotes = [
    'Valid until: ${DateFormat('yyyy-MM-dd').format(est.expiryDate)}',
    if (est.subject != null && est.subject!.trim().isNotEmpty) 'Subject: ${est.subject!.trim()}',
    if (est.customerNotes != null && est.customerNotes!.trim().isNotEmpty) est.customerNotes!.trim(),
    if (est.terms != null && est.terms!.trim().isNotEmpty) 'Terms: ${est.terms!.trim()}',
  ].join(' | ');

  final pdfBytes = ReceiptPdfHelper.buildReceiptPdf(
    companyName: company?.name ?? 'Apex Business',
    crNumber: company?.crNumber,
    vatNumber: company?.vatNumber,
    documentTitle: 'SALES ESTIMATE / QUOTATION',
    documentNumber: est.estimateNumber,
    dateStr: DateFormat('yyyy-MM-dd').format(est.issueDate),
    partyLabel: est.customerName,
    paymentMethod: est.displayStatus.toUpperCase(),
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
    subtotal: est.subtotal,
    taxTotal: est.taxAmount,
    total: est.totalAmount,
    notes: footerNotes,
    templateFamily: est.templateFamily,
  );

  final savedPath = await PlatformHelper.saveFileToDirectory(
    folder,
    'Estimate_${est.estimateNumber}.pdf',
    pdfBytes,
  );

  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        savedPath.isNotEmpty
            ? 'Estimate PDF exported (${est.templateFamily}): $savedPath'
            : 'Generated Estimate PDF (${pdfBytes.length} bytes).',
      ),
      backgroundColor: AppColors.primaryAccent,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// 1-Click Conversion dialog: Estimate -> GL-Posted Tax Invoice.
Future<void> showConvertEstimateDialog(
  BuildContext context,
  EstimateModel est, {
  void Function(InvoiceModel inv)? onConverted,
}) async {
  final store = ApexScope.of(context).apexStore;
  String paymentTerms = 'Net 15';
  DateTime dueDate = DateTime.now().add(const Duration(days: 15));
  final notesCtrl = TextEditingController(text: 'Converted from Estimate ${est.estimateNumber}');
  bool isSubmitting = false;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        title: Text('Convert ${est.estimateNumber} to Tax Invoice'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${est.customerName}  •  ${CurrencyFormatter.formatBHD(est.totalAmount)}',
                      style: AppTypography.cardHeading.copyWith(fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'This will issue a real Tax Invoice, lock ${est.estimateNumber} as CONVERTED, and post Dr AR (1200) / Cr Revenue (4010) & VAT Output (2100).',
                      style: AppTypography.metadata,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: paymentTerms,
                decoration: const InputDecoration(labelText: 'Payment Terms'),
                items: const [
                  DropdownMenuItem(value: 'Due on Receipt', child: Text('Due on Receipt')),
                  DropdownMenuItem(value: 'Net 15', child: Text('Net 15 (15 Days)')),
                  DropdownMenuItem(value: 'Net 30', child: Text('Net 30 (30 Days)')),
                  DropdownMenuItem(value: 'Net 60', child: Text('Net 60 (60 Days)')),
                ],
                onChanged: (v) {
                  setModalState(() {
                    paymentTerms = v ?? 'Net 15';
                    final days = switch (paymentTerms) {
                      'Net 15' => 15,
                      'Net 30' => 30,
                      'Net 60' => 60,
                      _ => 0,
                    };
                    dueDate = DateTime.now().add(Duration(days: days));
                  });
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'Invoice Reference / Notes'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: isSubmitting
                ? null
                : () async {
                    setModalState(() => isSubmitting = true);
                    final res = await store.convertEstimateToInvoice(
                      est.id,
                      options: {
                        'dueDate': dueDate.toUtc().toIso8601String(),
                        'paymentTerms': paymentTerms,
                        'templateFamily': est.templateFamily,
                        if (notesCtrl.text.trim().isNotEmpty) 'notes': notesCtrl.text.trim(),
                      },
                    );
                    if (!context.mounted) return;
                    Navigator.pop(ctx);
                    if (res.success) SystemSound.play(SystemSoundType.click);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res.message),
                        backgroundColor: res.success ? AppColors.success : AppColors.danger,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                    if (res.success && res.invoice != null && onConverted != null) {
                      onConverted(res.invoice!);
                    }
                  },
            icon: isSubmitting
                ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.transform_outlined, size: 16),
            label: const Text('Convert & Post Invoice'),
          ),
        ],
      ),
    ),
  );
  notesCtrl.dispose();
}

/// Modal dialog for drafting or sending a non-posting Estimate / Quotation.
class CreateEstimateModal extends StatefulWidget {
  final ValueChanged<EstimateModel> onEstimateCreated;

  const CreateEstimateModal({super.key, required this.onEstimateCreated});

  @override
  State<CreateEstimateModal> createState() => _CreateEstimateModalState();
}

class _EstimateLineDraft {
  String? productId;
  final TextEditingController descriptionCtrl = TextEditingController();
  final TextEditingController specsCtrl = TextEditingController();
  final TextEditingController qtyCtrl = TextEditingController(text: '1');
  final TextEditingController priceCtrl = TextEditingController(text: '0.000');
  final TextEditingController discountCtrl = TextEditingController(text: '0.000');
  double taxRate = 0.10;

  double get qty => double.tryParse(qtyCtrl.text) ?? 0.0;
  double get price => double.tryParse(priceCtrl.text) ?? 0.0;
  double get discount => double.tryParse(discountCtrl.text) ?? 0.0;
  double get lineGross => qty * price;
  double get discounted => (lineGross - discount).clamp(0.0, double.infinity);

  void dispose() {
    descriptionCtrl.dispose();
    specsCtrl.dispose();
    qtyCtrl.dispose();
    priceCtrl.dispose();
    discountCtrl.dispose();
  }
}

class _CreateEstimateModalState extends State<CreateEstimateModal> {
  String? _customerId;
  String _initialStatus = 'SENT';
  String _templateFamily = 'APEX_MODERN';
  bool _isTaxInclusive = false;
  DateTime _expiryDate = DateTime.now().add(const Duration(days: 30));
  final _subjectCtrl = TextEditingController();
  final _orderNumberCtrl = TextEditingController();
  final _notesCtrl = TextEditingController(text: 'Quote valid for 30 days. Zero GL impact until converted.');
  final _termsCtrl = TextEditingController(text: '50% deposit upon PO acceptance, balance net 15 days.');
  final List<_EstimateLineDraft> _lines = [_EstimateLineDraft()];
  bool _isSubmitting = false;

  double get _subtotal => _lines.fold(0.0, (s, l) {
        if (_isTaxInclusive && l.taxRate > 0) {
          return s + (l.discounted / (1 + l.taxRate));
        }
        return s + l.discounted;
      });

  double get _taxAmount => _lines.fold(0.0, (s, l) {
        if (_isTaxInclusive && l.taxRate > 0) {
          return s + (l.discounted - (l.discounted / (1 + l.taxRate)));
        }
        return s + (l.discounted * l.taxRate);
      });

  double get _totalAmount => _subtotal + _taxAmount;

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _orderNumberCtrl.dispose();
    _notesCtrl.dispose();
    _termsCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final store = ApexScope.of(context).apexStore;
    final validLines = _lines.where((l) => l.descriptionCtrl.text.trim().length >= 2 && l.qty > 0).toList();
    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one line item with description and quantity > 0.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    final res = await store.createEstimate({
      if (_customerId != null) 'customerId': _customerId,
      if (_orderNumberCtrl.text.trim().isNotEmpty) 'orderNumber': _orderNumberCtrl.text.trim(),
      if (_subjectCtrl.text.trim().isNotEmpty) 'subject': _subjectCtrl.text.trim(),
      'expiryDate': _expiryDate.toUtc().toIso8601String(),
      'templateFamily': _templateFamily,
      'isTaxInclusive': _isTaxInclusive,
      if (_notesCtrl.text.trim().isNotEmpty) 'customerNotes': _notesCtrl.text.trim(),
      if (_termsCtrl.text.trim().isNotEmpty) 'terms': _termsCtrl.text.trim(),
      'status': _initialStatus,
      'items': validLines
          .map((l) => {
                if (l.productId != null) 'productId': l.productId,
                'description': l.descriptionCtrl.text.trim(),
                if (l.specsCtrl.text.trim().isNotEmpty) 'specifications': l.specsCtrl.text.trim(),
                'quantity': l.qty,
                'unitPrice': l.price,
                'discountAmount': l.discount,
                'taxRate': l.taxRate,
              })
          .toList(),
    });
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (res.success && res.estimate != null) {
      Navigator.pop(context);
      widget.onEstimateCreated(res.estimate!);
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
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 740),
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
                      const Icon(Icons.request_quote_outlined, color: AppColors.primaryAccent),
                      const SizedBox(width: 10),
                      Text('Create Sales Estimate / Quotation', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Non-posting commercial quote: zero GL or AR impact until 1-click converted into a Tax Invoice.',
                style: AppTypography.metadata,
              ),
              const Divider(height: 20),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String?>(
                              initialValue: _customerId,
                              decoration: const InputDecoration(labelText: 'Customer'),
                              items: [
                                const DropdownMenuItem<String?>(value: null, child: Text('Walk-in / Prospect')),
                                ...store.customers.map(
                                  (c) => DropdownMenuItem<String?>(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
                                ),
                              ],
                              onChanged: (v) => setState(() => _customerId = v),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _initialStatus,
                              decoration: const InputDecoration(labelText: 'Initial Status'),
                              items: const [
                                DropdownMenuItem(value: 'DRAFT', child: Text('Save as Draft')),
                                DropdownMenuItem(value: 'SENT', child: Text('Mark as Sent')),
                              ],
                              onChanged: (v) => setState(() => _initialStatus = v ?? 'SENT'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _expiryDate,
                                  firstDate: DateTime.now(),
                                  lastDate: DateTime.now().add(const Duration(days: 365)),
                                );
                                if (picked != null) setState(() => _expiryDate = picked);
                              },
                              child: InputDecorator(
                                decoration: const InputDecoration(labelText: 'Valid Until'),
                                child: Text(DateFormat('yyyy-MM-dd').format(_expiryDate)),
                              ),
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
                              controller: _subjectCtrl,
                              decoration: const InputDecoration(labelText: 'Subject / Proposal Title', hintText: 'e.g. Workstation Hardware Supply Q4'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _orderNumberCtrl,
                              decoration: const InputDecoration(labelText: 'RFQ / Ref #'),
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
                      const SizedBox(height: 10),
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Tax-Inclusive Unit Pricing', style: TextStyle(fontSize: 13)),
                        value: _isTaxInclusive,
                        onChanged: (v) => setState(() => _isTaxInclusive = v),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Quoted Items & Technical Specs', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                          TextButton.icon(
                            onPressed: () => setState(() => _lines.add(_EstimateLineDraft())),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add Line'),
                          ),
                        ],
                      ),
                      ..._lines.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final line = entry.value;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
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
                                    flex: 3,
                                    child: DropdownButtonFormField<String?>(
                                      initialValue: line.productId,
                                      decoration: const InputDecoration(labelText: 'Catalog Product (Optional)', isDense: true),
                                      items: [
                                        const DropdownMenuItem<String?>(value: null, child: Text('Custom Service / Item')),
                                        ...store.products.map(
                                          (p) => DropdownMenuItem<String?>(
                                            value: p.id,
                                            child: Text('${p.sku} - ${p.name}', overflow: TextOverflow.ellipsis),
                                          ),
                                        ),
                                      ],
                                      onChanged: (pid) {
                                        setState(() {
                                          line.productId = pid;
                                          if (pid != null) {
                                            final prod = store.products.where((p) => p.id == pid).firstOrNull;
                                            if (prod != null) {
                                              line.descriptionCtrl.text = prod.name;
                                              line.specsCtrl.text = prod.description ?? '';
                                              line.priceCtrl.text = prod.sellingPrice.toStringAsFixed(3);
                                              final normalizedTax = prod.taxRate > 1 ? prod.taxRate / 100.0 : prod.taxRate;
                                              line.taxRate = normalizedTax > 0 ? 0.10 : 0.0;
                                            }
                                          }
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 3,
                                    child: TextField(
                                      controller: line.descriptionCtrl,
                                      decoration: const InputDecoration(labelText: 'Item Description *', isDense: true),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  if (_lines.length > 1)
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                                      onPressed: () => setState(() {
                                        final rem = _lines.removeAt(idx);
                                        rem.dispose();
                                      }),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: line.qtyCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Qty', isDense: true),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: line.priceCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Unit Price (BHD)', isDense: true),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: line.discountCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Discount (BHD)', isDense: true),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: DropdownButtonFormField<double>(
                                      initialValue: line.taxRate,
                                      decoration: const InputDecoration(labelText: 'VAT', isDense: true),
                                      items: const [
                                        DropdownMenuItem(value: 0.10, child: Text('10% Standard')),
                                        DropdownMenuItem(value: 0.0, child: Text('0% Zero/Exempt')),
                                      ],
                                      onChanged: (v) => setState(() => line.taxRate = v ?? 0.10),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: line.specsCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Technical Specifications / Warranty / Notes',
                                  isDense: true,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _notesCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(labelText: 'Customer Notes'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _termsCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(labelText: 'Commercial Terms & Validity'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 20),
              Wrap(
                spacing: 16,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Subtotal: ${CurrencyFormatter.formatBHD(_subtotal)}  •  VAT: ${CurrencyFormatter.formatBHD(_taxAmount)}  •  Total: ${CurrencyFormatter.formatBHD(_totalAmount)}',
                    style: AppTypography.cardHeading.copyWith(fontSize: 13),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: _isSubmitting ? null : _submit,
                        icon: _isSubmitting
                            ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.check, size: 16),
                        label: const Text('Save Estimate'),
                      ),
                    ],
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

/// Full-page Option 1 Hub view for a selected Estimate / Quotation.
class EstimateHubView extends StatelessWidget {
  final EstimateModel estimate;
  final VoidCallback onBack;
  final ValueChanged<InvoiceModel>? onConvertedToInvoice;

  const EstimateHubView({
    super.key,
    required this.estimate,
    required this.onBack,
    this.onConvertedToInvoice,
  });

  @override
  Widget build(BuildContext context) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final company = scope.authService.currentCompany;
    final canMutate = scope.authService.hasPermission('invoicing.edit');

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
                    label: const Text('Back to Estimates'),
                  ),
                  Text(estimate.estimateNumber, style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                  StatusBadge.fromStatus(estimate.displayStatus),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (canMutate && !estimate.isConverted && estimate.status != 'DECLINED') ...[
                    if (estimate.status == 'DRAFT')
                      OutlinedButton.icon(
                        onPressed: () => store.updateEstimateStatus(estimate.id, 'SENT'),
                        icon: const Icon(Icons.send_outlined, size: 16),
                        label: const Text('Mark Sent'),
                      ),
                    if (estimate.status != 'ACCEPTED')
                      OutlinedButton.icon(
                        onPressed: () => store.updateEstimateStatus(estimate.id, 'ACCEPTED'),
                        icon: const Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
                        label: const Text('Accept'),
                      ),
                    ElevatedButton.icon(
                      onPressed: () => showConvertEstimateDialog(
                        context,
                        estimate,
                        onConverted: onConvertedToInvoice,
                      ),
                      icon: const Icon(Icons.transform_outlined, size: 16),
                      label: const Text('Convert to Invoice'),
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryAccent),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => exportEstimatePdf(context, estimate),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text('Export PDF'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 900;
              final canvasCard = Container(
                padding: const EdgeInsets.all(32),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 12, offset: Offset(0, 4))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(company?.name ?? 'Apex Business', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                              if (company?.vatNumber != null)
                                Text('VAT TRN: ${company!.vatNumber}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                              if (estimate.subject != null && estimate.subject!.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text('Subject: ${estimate.subject}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
                              ],
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text('SALES ESTIMATE', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8))),
                            Text(estimate.estimateNumber, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text('Issued: ${DateFormat('dd MMM yyyy').format(estimate.issueDate)}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                            Text('Expires: ${DateFormat('dd MMM yyyy').format(estimate.expiryDate)}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: 26),
                    Text('Quoted To: ${estimate.customerName}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            color: const Color(0xFFF8FAFC),
                            child: const Row(
                              children: [
                                Expanded(flex: 5, child: Text('ITEM & TECHNICAL SPECS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF334155)))),
                                SizedBox(width: 60, child: Text('QTY', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF334155)))),
                                SizedBox(width: 90, child: Text('UNIT (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF334155)))),
                                SizedBox(width: 90, child: Text('TOTAL (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF334155)))),
                              ],
                            ),
                          ),
                          ...estimate.items.map((l) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFF1F5F9)))),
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
                                              child: Text(l.specifications!, style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569))),
                                            ),
                                          if (l.discountAmount > 0)
                                            Padding(
                                              padding: const EdgeInsets.only(top: 2),
                                              child: Text('Discount: -${CurrencyFormatter.formatBHD(l.discountAmount)}', style: const TextStyle(fontSize: 10.5, color: AppColors.success)),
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
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        width: 280,
                        child: Column(
                          children: [
                            _kvRow('Subtotal', CurrencyFormatter.formatBHD(estimate.subtotal)),
                            const SizedBox(height: 4),
                            _kvRow('Estimated VAT (10%)', CurrencyFormatter.formatBHD(estimate.taxAmount)),
                            const Divider(height: 14),
                            _kvRow('Quoted Total', CurrencyFormatter.formatBHD(estimate.totalAmount), bold: true),
                          ],
                        ),
                      ),
                    ),
                    if (estimate.customerNotes != null || estimate.terms != null) ...[
                      const Divider(height: 24),
                      if (estimate.customerNotes != null) Text('Notes: ${estimate.customerNotes}', style: AppTypography.metadata),
                      if (estimate.terms != null) Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Terms: ${estimate.terms}', style: AppTypography.metadata),
                      ),
                    ],
                  ],
                ),
              );

              final rightRail = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(child: Text('Pre-Sales Pipeline', style: AppTypography.cardHeading, overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 8),
                            StatusBadge.fromStatus(estimate.isConverted ? 'Converted' : 'Non-Posting'),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          estimate.isConverted
                              ? 'This estimate has been converted into a binding Tax Invoice (${estimate.convertedInvoiceId ?? ''}) and locked from edits.'
                              : 'Estimates do not affect Inventory, Accounts Receivable, or VAT journals until converted to an invoice.',
                          style: AppTypography.bodySecondary,
                        ),
                        const SizedBox(height: 12),
                        _kvRow('Template', estimate.templateFamily),
                        const SizedBox(height: 4),
                        _kvRow('Pricing Mode', estimate.isTaxInclusive ? 'Tax Inclusive' : 'Tax Exclusive'),
                        if (canMutate && !estimate.isConverted && estimate.status != 'DECLINED') ...[
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            onPressed: () => store.updateEstimateStatus(estimate.id, 'DECLINED'),
                            icon: const Icon(Icons.close, size: 15, color: AppColors.danger),
                            label: const Text('Mark Declined', style: TextStyle(color: AppColors.danger)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );

              if (isNarrow) {
                return Column(children: [canvasCard, const SizedBox(height: 16), rightRail]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 65, child: canvasCard),
                  const SizedBox(width: 24),
                  Expanded(flex: 35, child: rightRail),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _kvRow(String label, String val, {bool bold = false}) {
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
}

/// Searchable list table + KPI summary cards for Estimates Smart View.
class EstimatesSection extends StatelessWidget {
  final List<EstimateModel> estimates;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final DateTimeRange? dateRange;
  final ValueChanged<DateTimeRange?>? onDateRangeChanged;
  final ValueChanged<EstimateModel> onOpenEstimate;
  final VoidCallback onCreateEstimate;
  final void Function(InvoiceModel inv)? onConvertedToInvoice;

  const EstimatesSection({
    super.key,
    required this.estimates,
    required this.searchQuery,
    required this.onSearchChanged,
    this.dateRange,
    this.onDateRangeChanged,
    required this.onOpenEstimate,
    required this.onCreateEstimate,
    this.onConvertedToInvoice,
  });

  @override
  Widget build(BuildContext context) {
    final q = searchQuery.trim().toLowerCase();
    final filtered = estimates.where((e) {
      if (!matchesDateRange(e.issueDate, dateRange)) return false;
      if (q.isEmpty) return true;
      return e.estimateNumber.toLowerCase().contains(q) ||
          e.customerName.toLowerCase().contains(q) ||
          (e.subject ?? '').toLowerCase().contains(q);
    }).toList();

    final openTotal = filtered
        .where((e) => !e.isConverted && e.status != 'DECLINED')
        .fold(0.0, (s, e) => s + e.totalAmount);
    final convertedCount = filtered.where((e) => e.isConverted).length;
    final convertedTotal = filtered.where((e) => e.isConverted).fold(0.0, (s, e) => s + e.totalAmount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: onSearchChanged,
                decoration: const InputDecoration(
                  hintText: 'Search estimates by quote #, customer, subject...',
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
            _kpiTile('Active Pipeline', CurrencyFormatter.formatBHD(openTotal), Icons.request_quote_outlined, AppColors.primaryAccent),
            const SizedBox(width: 14),
            _kpiTile('Converted Value', CurrencyFormatter.formatBHD(convertedTotal), Icons.check_circle_outline, AppColors.success),
            const SizedBox(width: 14),
            _kpiTile('Total Quotes', '${filtered.length} ($convertedCount won)', Icons.analytics_outlined, AppColors.secondaryText),
          ],
        ),
        const SizedBox(height: 20),
        AppCard(
          title: 'Sales Estimates & Quotations',
          subtitle: 'Click any Estimate to preview or 1-click convert into a Tax Invoice',
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                  child: Center(
                    child: Column(
                      children: [
                        Text('No Estimates found.', style: AppTypography.cardHeading),
                        const SizedBox(height: 6),
                        Text('Draft commercial quotes before invoicing customers.', style: AppTypography.bodySecondary),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: onCreateEstimate,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Create First Estimate'),
                        ),
                      ],
                    ),
                  ),
                )
              : Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.5),
                    1: FlexColumnWidth(2.0),
                    2: FlexColumnWidth(2.0),
                    3: FlexColumnWidth(1.2),
                    4: FlexColumnWidth(1.4),
                    5: FlexColumnWidth(1.2),
                    6: FlexColumnWidth(1.8),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('Estimate #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Customer', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Subject', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Valid Until', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Total (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((est) => TableRow(
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: InkWell(
                                onTap: () => onOpenEstimate(est),
                                child: Text(
                                  est.estimateNumber,
                                  style: const TextStyle(color: AppColors.primaryAccent, fontWeight: FontWeight.w700, fontSize: 12.5),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(est.customerName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(est.subject ?? '—', style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(DateFormat('dd MMM yy').format(est.expiryDate), style: AppTypography.metadata),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                CurrencyFormatter.formatBHD(est.totalAmount, includeSymbol: false),
                                textAlign: TextAlign.right,
                                style: AppTypography.financialTableAmount,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Center(child: StatusBadge.fromStatus(est.displayStatus)),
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
                                    tooltip: 'Open Estimate Hub',
                                    onPressed: () => onOpenEstimate(est),
                                  ),
                                  if (!est.isConverted && est.status != 'DECLINED')
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      icon: const Icon(Icons.transform_outlined, size: 16, color: AppColors.primaryAccent),
                                      tooltip: 'Convert to Tax Invoice',
                                      onPressed: () => showConvertEstimateDialog(
                                        context,
                                        est,
                                        onConverted: onConvertedToInvoice,
                                      ),
                                    ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16, color: AppColors.secondaryText),
                                    tooltip: 'Export PDF',
                                    onPressed: () => exportEstimatePdf(context, est),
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

  Widget _kpiTile(String title, String val, IconData icon, Color color) {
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
}
