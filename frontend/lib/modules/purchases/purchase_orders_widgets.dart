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

/// Exports a Purchase Order PDF using the shared PDF template generator.
Future<void> exportPurchaseOrderPdf(BuildContext context, PurchaseOrderModel po) async {
  final scope = ApexScope.of(context);
  final company = scope.authService.currentCompany;
  final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

  final lines = po.items
      .map((l) => PdfReceiptLine(
            description: l.specifications != null && l.specifications!.trim().isNotEmpty
                ? '${l.description} [${l.specifications!.trim()}]'
                : l.description,
            quantity: l.quantity,
            unitPrice: l.unitCost,
            lineTotal: l.totalAmount,
          ))
      .toList();

  final notes = [
    if (po.expectedDate != null) 'Expected Delivery: ${DateFormat('yyyy-MM-dd').format(po.expectedDate!)}',
    if (po.expenseAccountCode != null) 'Account: ${po.expenseAccountCode} ${po.expenseAccountName ?? ''}',
    if (po.notes != null && po.notes!.trim().isNotEmpty) po.notes!.trim(),
    if (po.terms != null && po.terms!.trim().isNotEmpty) 'Terms: ${po.terms!.trim()}',
  ].join(' | ');

  final pdfBytes = ReceiptPdfHelper.buildReceiptPdf(
    companyName: company?.name ?? 'Apex Business',
    crNumber: company?.crNumber,
    vatNumber: company?.vatNumber,
    documentTitle: 'PURCHASE ORDER',
    documentNumber: po.poNumber,
    dateStr: DateFormat('yyyy-MM-dd').format(po.orderDate),
    partyLabel: po.supplierName,
    paymentMethod: po.displayStatus.toUpperCase(),
    lines: lines,
    subtotal: po.subtotal,
    taxTotal: po.taxAmount,
    total: po.totalAmount,
    notes: notes.isNotEmpty ? notes : null,
  );

  final savedPath = await PlatformHelper.saveFileToDirectory(
    folder,
    'PO_${po.poNumber}.pdf',
    pdfBytes,
  );

  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        savedPath.isNotEmpty
            ? 'Purchase Order PDF exported: $savedPath'
            : 'Generated PO PDF (${pdfBytes.length} bytes).',
      ),
      backgroundColor: AppColors.primaryAccent,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// 1-Click Conversion dialog: Purchase Order -> GL-Posted Purchase Bill (+ optional Stock Receipt).
Future<void> showConvertPurchaseOrderDialog(
  BuildContext context,
  PurchaseOrderModel po, {
  VoidCallback? onConverted,
}) async {
  final store = ApexScope.of(context).apexStore;
  String paymentSource = 'CREDIT';
  bool updateStock = true;
  final notesCtrl = TextEditingController(text: 'Converted from PO ${po.poNumber}');
  bool isSubmitting = false;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        title: Text('Convert ${po.poNumber} to Purchase Bill'),
        content: SizedBox(
          width: 450,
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
                      '${po.supplierName}  •  ${CurrencyFormatter.formatBHD(po.totalAmount)}',
                      style: AppTypography.cardHeading.copyWith(fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'This creates a binding Supplier Bill, posts Expense/Inventory + Input VAT (2110) + Payables/Cash/Bank to GL, and locks ${po.poNumber}.',
                      style: AppTypography.metadata,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: paymentSource,
                decoration: const InputDecoration(labelText: 'Bill Settlement Source'),
                items: const [
                  DropdownMenuItem(value: 'CREDIT', child: Text('Credit / Accounts Payable (2010)')),
                  DropdownMenuItem(value: 'BANK', child: Text('Paid Immediately via Bank (1020)')),
                  DropdownMenuItem(value: 'CASH', child: Text('Paid Immediately via Cash (1010)')),
                ],
                onChanged: (v) => setModalState(() => paymentSource = v ?? 'CREDIT'),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Receive catalog items into Inventory & update AVCO', style: TextStyle(fontSize: 13)),
                value: updateStock,
                onChanged: (v) => setModalState(() => updateStock = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'Bill Reference / Notes'),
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
                    final res = await store.convertPurchaseOrderToBill(
                      po.id,
                      paymentSource: paymentSource,
                      updateStock: updateStock,
                      notes: notesCtrl.text,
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
                    if (res.success && onConverted != null) onConverted();
                  },
            icon: isSubmitting
                ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.transform_outlined, size: 16),
            label: const Text('Convert & Post Bill'),
          ),
        ],
      ),
    ),
  );
  notesCtrl.dispose();
}

/// Detail modal for inspecting a Purchase Order, changing status, exporting PDF, or converting to Bill.
Future<void> showPurchaseOrderDetailsDialog(
  BuildContext context,
  PurchaseOrderModel po, {
  VoidCallback? onConverted,
}) async {
  final store = ApexScope.of(context).apexStore;

  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(po.poNumber),
          StatusBadge.fromStatus(po.displayStatus),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Supplier: ${po.supplierName}', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
              const SizedBox(height: 4),
              Text(
                'Order Date: ${DateFormat('dd MMM yyyy').format(po.orderDate)}'
                '${po.expectedDate != null ? '  •  Expected: ${DateFormat('dd MMM yyyy').format(po.expectedDate!)}' : ''}',
                style: AppTypography.metadata,
              ),
              if (po.expenseAccountCode != null) ...[
                const SizedBox(height: 4),
                Text('Target Account: ${po.expenseAccountCode} - ${po.expenseAccountName ?? ''}', style: AppTypography.metadata),
              ],
              const Divider(height: 18),
              ...po.items.map((it) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${it.description} (x${it.quantity})', style: AppTypography.bodyMedium),
                              if (it.specifications != null && it.specifications!.isNotEmpty)
                                Text(it.specifications!, style: AppTypography.metadata),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(CurrencyFormatter.formatBHD(it.totalAmount), style: AppTypography.financialTableAmount),
                      ],
                    ),
                  )),
              const Divider(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Estimated PO Total (incl. VAT)', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                  Text(CurrencyFormatter.formatBHD(po.totalAmount), style: AppTypography.cardHeading.copyWith(color: AppColors.primaryAccent)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                po.isBilled
                    ? 'Converted to Supplier Bill (locked).'
                    : 'Non-posting PO: Zero Payables (2010) or Inventory impact until converted to a Bill.',
                style: AppTypography.metadata,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        OutlinedButton.icon(
          onPressed: () => exportPurchaseOrderPdf(context, po),
          icon: const Icon(Icons.picture_as_pdf_outlined, size: 15),
          label: const Text('Export PDF'),
        ),
        if (!po.isBilled && po.status != 'CANCELLED') ...[
          if (po.status == 'DRAFT')
            OutlinedButton(
              onPressed: () async {
                final res = await store.updatePurchaseOrderStatus(po.id, 'ISSUED');
                if (context.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
                }
              },
              child: const Text('Mark Issued'),
            ),
          if (po.status == 'ISSUED')
            OutlinedButton(
              onPressed: () async {
                final res = await store.updatePurchaseOrderStatus(po.id, 'RECEIVED');
                if (context.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
                }
              },
              child: const Text('Mark Received'),
            ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              showConvertPurchaseOrderDialog(context, po, onConverted: onConverted);
            },
            icon: const Icon(Icons.transform_outlined, size: 16),
            label: const Text('Convert to Bill'),
          ),
        ],
      ],
    ),
  );
}

/// Modal dialog for creating a new non-posting Purchase Order.
class CreatePurchaseOrderModal extends StatefulWidget {
  final VoidCallback onPoCreated;

  const CreatePurchaseOrderModal({super.key, required this.onPoCreated});

  @override
  State<CreatePurchaseOrderModal> createState() => _CreatePurchaseOrderModalState();
}

class _PoLineDraft {
  String? productId;
  final TextEditingController descriptionCtrl = TextEditingController();
  final TextEditingController specsCtrl = TextEditingController();
  final TextEditingController qtyCtrl = TextEditingController(text: '1');
  final TextEditingController costCtrl = TextEditingController(text: '0.000');
  double taxRate = 0.10;

  double get qty => double.tryParse(qtyCtrl.text) ?? 0.0;
  double get cost => double.tryParse(costCtrl.text) ?? 0.0;
  double get net => qty * cost;
  double get tax => net * taxRate;

  void dispose() {
    descriptionCtrl.dispose();
    specsCtrl.dispose();
    qtyCtrl.dispose();
    costCtrl.dispose();
  }
}

class _CreatePurchaseOrderModalState extends State<CreatePurchaseOrderModal> {
  String? _supplierId;
  String? _expenseAccountId;
  String _status = 'ISSUED';
  DateTime _expectedDate = DateTime.now().add(const Duration(days: 7));
  final _notesCtrl = TextEditingController();
  final _termsCtrl = TextEditingController(text: 'Delivery to Manama main warehouse; net 30 from receipt.');
  final List<_PoLineDraft> _lines = [_PoLineDraft()];
  bool _isSubmitting = false;

  double get _subtotal => _lines.fold(0.0, (s, l) => s + l.net);
  double get _tax => _lines.fold(0.0, (s, l) => s + l.tax);
  double get _total => _subtotal + _tax;

  @override
  void dispose() {
    _notesCtrl.dispose();
    _termsCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final store = ApexScope.of(context).apexStore;
    if (_supplierId == null || _supplierId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select a supplier.')));
      return;
    }
    final validLines = _lines.where((l) => l.descriptionCtrl.text.trim().isNotEmpty && l.qty > 0).toList();
    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add at least one item line.')));
      return;
    }

    setState(() => _isSubmitting = true);
    final res = await store.createPurchaseOrder({
      'supplierId': _supplierId,
      if (_expenseAccountId != null) 'expenseAccountId': _expenseAccountId,
      'expectedDate': _expectedDate.toUtc().toIso8601String(),
      'status': _status,
      if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
      if (_termsCtrl.text.trim().isNotEmpty) 'terms': _termsCtrl.text.trim(),
      'items': validLines
          .map((l) => {
                if (l.productId != null) 'productId': l.productId,
                'description': l.descriptionCtrl.text.trim(),
                if (l.specsCtrl.text.trim().isNotEmpty) 'specifications': l.specsCtrl.text.trim(),
                'quantity': l.qty,
                'unitCost': l.cost,
                'taxRate': l.taxRate,
              })
          .toList(),
    });
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (res.success) {
      Navigator.pop(context);
      widget.onPoCreated();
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
    final expenseAccounts = store.chartOfAccounts
        .where((a) => a.category == 'EXPENSE' || a.code == '1300' || a.code == '5010')
        .toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 700),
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
                      const Icon(Icons.shopping_cart_checkout_outlined, color: AppColors.primaryAccent),
                      const SizedBox(width: 10),
                      Text('Create Purchase Order (PO)', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Non-posting procurement order: zero AP (2010) or stock change until converted into a Bill.',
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
                            flex: 2,
                            child: DropdownButtonFormField<String?>(
                              initialValue: _supplierId,
                              decoration: const InputDecoration(labelText: 'Supplier *'),
                              items: store.suppliers
                                  .map((s) => DropdownMenuItem<String?>(
                                        value: s.id,
                                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) => setState(() => _supplierId = v),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String?>(
                              initialValue: _expenseAccountId,
                              decoration: const InputDecoration(labelText: 'Default Account (COGS / Expense)'),
                              items: [
                                const DropdownMenuItem<String?>(value: null, child: Text('Default 5010 - COGS')),
                                ...expenseAccounts.map(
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
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _status,
                              decoration: const InputDecoration(labelText: 'Initial Status'),
                              items: const [
                                DropdownMenuItem(value: 'ISSUED', child: Text('Issued to Supplier')),
                                DropdownMenuItem(value: 'DRAFT', child: Text('Save Draft')),
                              ],
                              onChanged: (v) => setState(() => _status = v ?? 'ISSUED'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _expectedDate,
                                  firstDate: DateTime.now().subtract(const Duration(days: 7)),
                                  lastDate: DateTime.now().add(const Duration(days: 365)),
                                );
                                if (picked != null) setState(() => _expectedDate = picked);
                              },
                              child: InputDecorator(
                                decoration: const InputDecoration(labelText: 'Expected Delivery Date'),
                                child: Text(DateFormat('yyyy-MM-dd').format(_expectedDate)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Order Lines', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                          TextButton.icon(
                            onPressed: () => setState(() => _lines.add(_PoLineDraft())),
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
                                        const DropdownMenuItem<String?>(value: null, child: Text('Custom Purchase Line')),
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
                                              line.costCtrl.text = prod.purchaseCost.toStringAsFixed(3);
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
                                      decoration: const InputDecoration(labelText: 'Description *', isDense: true),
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
                                      controller: line.costCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Unit Cost (BHD)', isDense: true),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: DropdownButtonFormField<double>(
                                      initialValue: line.taxRate,
                                      decoration: const InputDecoration(labelText: 'VAT', isDense: true),
                                      items: const [
                                        DropdownMenuItem(value: 0.10, child: Text('10% VAT')),
                                        DropdownMenuItem(value: 0.0, child: Text('0% Exempt')),
                                      ],
                                      onChanged: (v) => setState(() => line.taxRate = v ?? 0.10),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: line.specsCtrl,
                                decoration: const InputDecoration(labelText: 'Specifications / Part Numbers', isDense: true),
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
                              decoration: const InputDecoration(labelText: 'Internal / Supplier Notes'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _termsCtrl,
                              decoration: const InputDecoration(labelText: 'Delivery & Payment Terms'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Subtotal: ${CurrencyFormatter.formatBHD(_subtotal)}  •  VAT: ${CurrencyFormatter.formatBHD(_tax)}  •  Total: ${CurrencyFormatter.formatBHD(_total)}',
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
                        label: const Text('Create PO'),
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

/// Tab section displaying Purchase Orders with 1-click conversion into Bills.
class PurchaseOrdersSection extends StatelessWidget {
  final List<PurchaseOrderModel> purchaseOrders;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final DateTimeRange? dateRange;
  final ValueChanged<DateTimeRange?>? onDateRangeChanged;
  final VoidCallback onCreatePo;
  final VoidCallback? onConvertedToBill;

  const PurchaseOrdersSection({
    super.key,
    required this.purchaseOrders,
    required this.searchQuery,
    required this.onSearchChanged,
    this.dateRange,
    this.onDateRangeChanged,
    required this.onCreatePo,
    this.onConvertedToBill,
  });

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final q = searchQuery.trim().toLowerCase();
    final filtered = purchaseOrders.where((po) {
      if (!matchesDateRange(po.orderDate, dateRange)) return false;
      if (q.isEmpty) return true;
      return po.poNumber.toLowerCase().contains(q) ||
          po.supplierName.toLowerCase().contains(q) ||
          (po.notes ?? '').toLowerCase().contains(q);
    }).toList();

    final openCommitments = filtered
        .where((p) => !p.isBilled && p.status != 'CANCELLED')
        .fold(0.0, (s, p) => s + p.totalAmount);
    final billedCount = filtered.where((p) => p.isBilled).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: onSearchChanged,
                decoration: const InputDecoration(
                  hintText: 'Search POs by number, supplier name, notes...',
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
            _kpiTile('Open Commitments', CurrencyFormatter.formatBHD(openCommitments), Icons.shopping_cart_outlined, AppColors.primaryAccent),
            const SizedBox(width: 14),
            _kpiTile('Purchase Orders', '${filtered.length} total', Icons.list_alt_outlined, AppColors.secondaryText),
            const SizedBox(width: 14),
            _kpiTile('Converted to Bills', '$billedCount billed', Icons.receipt_long_outlined, AppColors.success),
          ],
        ),
        const SizedBox(height: 20),
        AppCard(
          title: 'Supplier Purchase Orders',
          subtitle: 'Non-posting procurement orders — click Convert to Bill to receive inventory and post AP',
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                  child: Center(
                    child: Column(
                      children: [
                        Text('No Purchase Orders recorded yet.', style: AppTypography.cardHeading),
                        const SizedBox(height: 6),
                        Text('Issue supplier POs before receiving goods or posting payable bills.', style: AppTypography.bodySecondary),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: onCreatePo,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Create First Purchase Order'),
                        ),
                      ],
                    ),
                  ),
                )
              : Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.5),
                    1: FlexColumnWidth(2.2),
                    2: FlexColumnWidth(1.2),
                    3: FlexColumnWidth(1.4),
                    4: FlexColumnWidth(1.3),
                    5: FlexColumnWidth(2.0),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('PO #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Supplier', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Expected', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Total (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((po) => TableRow(
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: InkWell(
                                onTap: () => showPurchaseOrderDetailsDialog(context, po, onConverted: onConvertedToBill),
                                child: Text(
                                  po.poNumber,
                                  style: const TextStyle(color: AppColors.primaryAccent, fontWeight: FontWeight.w700, fontSize: 12.5),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(po.supplierName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                po.expectedDate != null ? DateFormat('dd MMM yy').format(po.expectedDate!) : '—',
                                style: AppTypography.metadata,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                CurrencyFormatter.formatBHD(po.totalAmount, includeSymbol: false),
                                textAlign: TextAlign.right,
                                style: AppTypography.financialTableAmount,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Center(child: StatusBadge.fromStatus(po.displayStatus)),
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
                                    tooltip: 'View PO Details',
                                    onPressed: () => showPurchaseOrderDetailsDialog(context, po, onConverted: onConvertedToBill),
                                  ),
                                  if (!po.isBilled && po.status != 'CANCELLED')
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      icon: const Icon(Icons.transform_outlined, size: 16, color: AppColors.primaryAccent),
                                      tooltip: 'Convert to Purchase Bill',
                                      onPressed: () => showConvertPurchaseOrderDialog(context, po, onConverted: onConvertedToBill),
                                    ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16, color: AppColors.secondaryText),
                                    tooltip: 'Export PDF',
                                    onPressed: () => exportPurchaseOrderPdf(context, po),
                                  ),
                                  if (!po.isBilled && po.status != 'CANCELLED')
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      icon: const Icon(Icons.cancel_outlined, size: 16, color: AppColors.danger),
                                      tooltip: 'Cancel PO',
                                      onPressed: () async {
                                        final res = await store.updatePurchaseOrderStatus(po.id, 'CANCELLED');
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
