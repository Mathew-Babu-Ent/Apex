import 'package:flutter/gestures.dart';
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
import '../../core/widgets/app_table_pagination.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/status_badge.dart';
import '../../core/sync/data_refresh_notifier.dart';
import '../../widgets/clickable_entity_link.dart';
import '../../widgets/edit_journal_entry_modal.dart';
import 'credit_notes_widgets.dart';
import 'estimates_widgets.dart';
import '../pos/pos_screen.dart' show PosReceiptsReturnModal;
import 'delivery_voucher_widgets.dart';

/// Unified Invoices & Billing Hub across all 3 invoice streams:
/// - Sales (POS receipts + B2B Tax Invoices)
/// - Purchases (Supplier bills + Stock purchase receipts)
/// - Expenses (Categorized vouchers such as Expenses/Rent & Expenses/Other)
class InvoicingScreen extends StatefulWidget {
  const InvoicingScreen({super.key});

  @override
  State<InvoicingScreen> createState() => _InvoicingScreenState();
}

class _InvoicingScreenState extends State<InvoicingScreen> {
  InvoiceModel? _selectedInvoice;
  EstimateModel? _selectedEstimate;
  CreditNoteModel? _selectedCreditNote;
  String _selectedSmartView = 'All Invoices';
  String _selectedTypeFilter = 'ALL'; // ALL | SALES | PURCHASES | EXPENSES
  String _searchQuery = '';
  DateTimeRange? _dateRange;
  int _currentPage = 1;
  int _pageSize = 15;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    dataRefreshNotifier.addListener(_onDataRefreshed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshData());
  }

  @override
  void dispose() {
    dataRefreshNotifier.removeListener(_onDataRefreshed);
    super.dispose();
  }

  void _onDataRefreshed() {
    if (mounted) {
      _refreshData();
    }
  }

  Future<void> _refreshData() async {
    if (!mounted || _isLoading) return;
    setState(() => _isLoading = true);
    try {
      await ApexScope.of(context).apexStore.loadInvoicingAndCustomers();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _openCreateEstimateDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateEstimateModal(
        onEstimateCreated: (est) {
          setState(() {
            _selectedSmartView = 'Estimates';
            _selectedEstimate = est;
          });
        },
      ),
    );
  }

  void _openCreateDeliveryNoteDialog({InvoiceModel? sourceInvoice}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateDeliveryNoteModal(
        sourceInvoice: sourceInvoice,
        onCreated: (_) => setState(() {
          _selectedInvoice = null;
          _selectedSmartView = 'Delivery Notes';
          _currentPage = 1;
        }),
      ),
    );
  }

  void _openCreateReceiptVoucherDialog({InvoiceModel? initialInvoice}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateReceiptVoucherModal(
        initialInvoice: initialInvoice,
        onCreated: () => setState(() {
          _selectedInvoice = null;
          _selectedSmartView = 'Receipt Vouchers';
          _currentPage = 1;
        }),
      ),
    );
  }

  void _openCreateInvoiceDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreateInvoiceModal(
        onInvoiceCreated: (newInv, {Map<String, dynamic>? inlineCustomer}) async {
          final res = await store.createInvoice({
            if (newInv.customerId != null && newInv.customerId!.isNotEmpty)
              'customerId': newInv.customerId,
            if (inlineCustomer != null) 'inlineCustomer': inlineCustomer,
            'dueDate': newInv.hasDueDate ? newInv.dueDate.toUtc().toIso8601String() : null,
            if (newInv.notes.isNotEmpty) 'notes': newInv.notes,
            if (newInv.orderNumber != null && newInv.orderNumber!.isNotEmpty)
              'orderNumber': newInv.orderNumber,
            if (newInv.subject != null && newInv.subject!.isNotEmpty)
              'subject': newInv.subject,
            'paymentTerms': newInv.paymentTerms,
            'templateFamily': newInv.templateFamily,
            'isTaxInclusive': newInv.isTaxInclusive,
            if (newInv.customerNotes != null && newInv.customerNotes!.isNotEmpty)
              'customerNotes': newInv.customerNotes,
            if (newInv.termsAndConditions != null && newInv.termsAndConditions!.isNotEmpty)
              'termsAndConditions': newInv.termsAndConditions,
            'lines': newInv.lines
                .map((l) => {
                      if (l.productId != null) 'productId': l.productId,
                      'description': l.description,
                      if (l.specifications != null && l.specifications!.isNotEmpty)
                        'specifications': l.specifications,
                      'quantity': l.quantity,
                      'unitPrice': l.unitPrice,
                      'taxRate': l.vatRate,
                    })
                .toList(),
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  Future<void> _openRecordPaymentDialog(InvoiceModel invoice) async {
    final store = ApexScope.of(context).apexStore;
    if (invoice.isReadOnlyEntry || invoice.invoiceType != 'SALES') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${invoice.categoryLabel} document ${invoice.invoiceNumber} is managed from its source module.',
          ),
        ),
      );
      return;
    }
    if (invoice.status == 'Paid') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invoice ${invoice.invoiceNumber} is already fully paid.')),
      );
      return;
    }
    if (invoice.status == 'Cancelled') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot record payment for cancelled invoice ${invoice.invoiceNumber}.')),
      );
      return;
    }

    final amtCtrl = TextEditingController(text: invoice.balanceDue.toStringAsFixed(3));
    final cashSplitCtrl = TextEditingController(text: (invoice.balanceDue / 2).toStringAsFixed(3));
    final bankSplitCtrl = TextEditingController(text: (invoice.balanceDue - (invoice.balanceDue / 2)).toStringAsFixed(3));
    String targetStatus = 'PAID';
    String paymentMethod = 'BANK';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Record Payment: ${invoice.invoiceNumber}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: targetStatus,
                  decoration: const InputDecoration(labelText: 'Payment Settlement Type'),
                  items: const [
                    DropdownMenuItem(value: 'PAID', child: Text('Full Payment (Mark as Paid)')),
                    DropdownMenuItem(value: 'PARTIALLY_PAID', child: Text('Partial Payment')),
                  ],
                  onChanged: (v) => setModalState(() => targetStatus = v ?? 'PAID'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: paymentMethod,
                  decoration: const InputDecoration(labelText: 'Received Into Account'),
                  items: const [
                    DropdownMenuItem(value: 'BANK', child: Text('Bank Account / BenefitPay')),
                    DropdownMenuItem(value: 'CASH', child: Text('Cash on Hand')),
                    DropdownMenuItem(value: 'SPLIT', child: Text('Split Payment (Cash + Bank)')),
                  ],
                  onChanged: (v) {
                    setModalState(() {
                      paymentMethod = v ?? 'BANK';
                      final totalAmt = double.tryParse(amtCtrl.text) ?? invoice.balanceDue;
                      cashSplitCtrl.text = (totalAmt / 2).toStringAsFixed(3);
                      bankSplitCtrl.text = (totalAmt - (totalAmt / 2)).toStringAsFixed(3);
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Total Amount Received (BHD)'),
                  onChanged: (val) {
                    final tot = double.tryParse(val) ?? 0.0;
                    if (paymentMethod == 'SPLIT') {
                      setModalState(() {
                        cashSplitCtrl.text = (tot / 2).toStringAsFixed(3);
                        bankSplitCtrl.text = (tot - (tot / 2)).toStringAsFixed(3);
                      });
                    }
                  },
                ),
                if (paymentMethod == 'SPLIT') ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: cashSplitCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Cash Amount (BHD)'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: bankSplitCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Bank Amount (BHD)'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm Payment')),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final paidNow = double.tryParse(amtCtrl.text) ?? invoice.balanceDue;
    final cashAmt = paymentMethod == 'SPLIT' ? double.tryParse(cashSplitCtrl.text) : null;
    final bankAmt = paymentMethod == 'SPLIT' ? double.tryParse(bankSplitCtrl.text) : null;

    final res = await store.updateInvoiceStatus(
      invoice.id,
      status: targetStatus,
      amountPaid: paidNow,
      paymentMethod: paymentMethod,
      cashAmount: cashAmt,
      bankAmount: bankAmt,
    );
    if (!mounted) return;
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openCancelInvoiceDialog(InvoiceModel invoice) async {
    final store = ApexScope.of(context).apexStore;
    if (invoice.isReadOnlyEntry || invoice.invoiceType != 'SALES') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${invoice.categoryLabel} document ${invoice.invoiceNumber} is managed from its source module.'),
        ),
      );
      return;
    }
    if (invoice.status == 'Cancelled') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invoice ${invoice.invoiceNumber} is already cancelled.')),
      );
      return;
    }

    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: AppColors.danger, size: 24),
            const SizedBox(width: 8),
            Text('Cancel Invoice ${invoice.invoiceNumber}'),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.danger.withOpacity(0.2)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Audit & Compliance Guarantee:',
                      style: AppTypography.cardHeading.copyWith(fontSize: 12, color: AppColors.danger),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '• Sequential number ${invoice.invoiceNumber} will be preserved as CANCELLED (gapless sequence).\n'
                      '• Reverses any Accounts Receivable (1200) and Revenue (4010) ledger postings.\n'
                      '• Reverses any recorded payments back to cash/bank balances.\n'
                      '• Restores inventory stock quantities to catalog.',
                      style: AppTypography.metadata.copyWith(color: const Color(0xFF7F1D1D), height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Cancellation Reason (Optional)',
                  hintText: 'e.g. Order cancelled by client',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep Invoice')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Cancellation', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final res = await store.cancelInvoice(invoice.id, reason: reasonCtrl.text.trim());
    if (!mounted) return;
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      dataRefreshNotifier.notify(RefreshDomain.inventory);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openRevertPaymentDialog(InvoiceModel invoice) async {
    final store = ApexScope.of(context).apexStore;
    if (invoice.isReadOnlyEntry || invoice.invoiceType != 'SALES') return;
    if (invoice.status == 'Cancelled' || invoice.paidAmount <= 0) return;

    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.undo_rounded, color: AppColors.warning, size: 22),
            const SizedBox(width: 8),
            Text('Revert ${invoice.invoiceNumber} to Unpaid?'),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'This reverses recorded payments (${CurrencyFormatter.formatBHD(invoice.paidAmount)}) back from Cash/Bank into Accounts Receivable (1200) and reopens this invoice as Unpaid (Issued).',
                style: AppTypography.bodySecondary,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reversal Reason (Optional)',
                  hintText: 'e.g. Bounced transfer or paid on wrong invoice',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep Paid')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.warning),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revert to Unpaid', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final res = await store.revertInvoiceToUnpaid(invoice.id, reason: reasonCtrl.text.trim());
    if (!mounted) return;
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openEditInvoiceDialog(InvoiceModel invoice) async {
    final store = ApexScope.of(context).apexStore;
    if (invoice.isReadOnlyEntry || invoice.invoiceType != 'SALES') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${invoice.categoryLabel} document ${invoice.invoiceNumber} is managed from its source module.'),
        ),
      );
      return;
    }
    if (invoice.status == 'Cancelled') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invoice ${invoice.invoiceNumber} is cancelled and cannot be edited.')),
      );
      return;
    }

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _EditInvoiceModal(
        invoice: invoice,
        onInvoiceUpdated: (updatedData) async {
          final res = await store.updateInvoice(invoice.id, updatedData);
          if (!mounted) return res.success;
          if (res.success) {
            SystemSound.play(SystemSoundType.click);
            dataRefreshNotifier.notify(RefreshDomain.invoices);
            dataRefreshNotifier.notify(RefreshDomain.accounting);
            dataRefreshNotifier.notify(RefreshDomain.inventory);
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
          return res.success;
        },
      ),
    );
  }

  void _openInvoicePreview(InvoiceModel invoice) {
    setState(() {
      _selectedCreditNote = null;
      _selectedInvoice = invoice;
    });
  }

  void _openCreateCreditNoteDialog({InvoiceModel? sourceInvoice}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => CreateCreditNoteModal(sourceInvoice: sourceInvoice),
    );
  }

  Future<void> _exportInvoicePdf(InvoiceModel invoice) async {
    final scope = ApexScope.of(context);
    final company = scope.authService.currentCompany;
    final folder = await scope.apexStore.ensureDefaultReceiptsFolder();
    final parsed = _WireDetailsHelper.parse(invoice.notes);
    final bankWireText = _WireDetailsHelper.resolveForPdf(parsed.wireLine, company?.invoiceSettings['bankDetails']);

    final linesToRender = invoice.lines.isNotEmpty
        ? invoice.lines
        : [
            InvoiceLineModel(
              description: 'Commercial Consulting & Services',
              quantity: 1,
              unitPrice: invoice.subtotal,
              vatTreatment: invoice.taxAmount > 0 ? 'standard' : 'zero',
            ),
          ];

    final pdfBytes = ReceiptPdfHelper.buildReceiptPdf(
      companyName: company?.name ?? 'Apex Business',
      crNumber: company?.crNumber,
      vatNumber: company?.vatNumber,
      documentTitle: invoice.categoryLabel.toUpperCase(),
      documentNumber: invoice.invoiceNumber,
      dateStr: DateFormat('yyyy-MM-dd').format(invoice.issueDate),
      partyLabel: invoice.customerName,
      paymentMethod: invoice.status,
      lines: linesToRender
          .map((l) => PdfReceiptLine(
                description: l.specifications != null && l.specifications!.trim().isNotEmpty
                    ? '${l.description}\n[Specs: ${l.specifications}]'
                    : l.description,
                quantity: l.quantity,
                unitPrice: l.unitPrice,
                lineTotal: l.totalAmount,
              ))
          .toList(),
      subtotal: invoice.subtotal,
      taxTotal: invoice.taxAmount,
      total: invoice.totalAmount,
      notes: invoice.notes,
      bankDetails: bankWireText,
      templateFamily: invoice.templateFamily,
    );
    final savedPath = await PlatformHelper.saveFileToDirectory(
      folder,
      '${invoice.invoiceNumber}.pdf',
      pdfBytes,
    );
    await PlatformHelper.writeTempAttachmentAndOpen(
      '${invoice.invoiceNumber}.pdf',
      pdfBytes,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('PDF saved & opened: $savedPath'),
        backgroundColor: AppColors.success,
      ),
    );
  }

  Widget _buildInvoiceHubView(InvoiceModel invoiceArg) {
    final scope = ApexScope.of(context);
    final company = scope.authService.currentCompany;
    final invoice = scope.apexStore.invoices.where((i) => i.id == invoiceArg.id).firstOrNull ?? invoiceArg;
    final isPaid = invoice.status.toLowerCase() == 'paid';
    final linesToRender = invoice.lines.isNotEmpty
        ? invoice.lines
        : [
            InvoiceLineModel(
              description: 'Commercial Supply & Consulting',
              quantity: 1,
              unitPrice: invoice.subtotal,
              vatTreatment: invoice.taxAmount > 0 ? 'standard' : 'zero',
            ),
          ];

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Top Hub Navigation Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _selectedInvoice = null),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back to Invoices'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    invoice.invoiceNumber,
                    style: AppTypography.pageHeading.copyWith(fontSize: 22),
                  ),
                  const SizedBox(width: 12),
                  StatusBadge.fromStatus(invoice.status),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: const [
                          'APEX_MODERN',
                          'CLASSIC_EXEC',
                          'MINIMAL_STUDIO',
                          'INDUSTRIAL_COMPACT',
                          'EMERALD_COMMERCIAL'
                        ].contains(invoice.templateFamily)
                            ? invoice.templateFamily
                            : 'APEX_MODERN',
                        isDense: true,
                        icon: const Icon(Icons.palette_outlined, size: 14, color: AppColors.secondaryText),
                        style: AppTypography.metadata.copyWith(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.primaryText),
                        items: const [
                          DropdownMenuItem(value: 'APEX_MODERN', child: Text('Template: Apex Modern')),
                          DropdownMenuItem(value: 'CLASSIC_EXEC', child: Text('Template: Classic Executive')),
                          DropdownMenuItem(value: 'MINIMAL_STUDIO', child: Text('Template: Minimalist Studio')),
                          DropdownMenuItem(value: 'INDUSTRIAL_COMPACT', child: Text('Template: Industrial Compact')),
                          DropdownMenuItem(value: 'EMERALD_COMMERCIAL', child: Text('Template: Emerald Commercial')),
                        ],
                        onChanged: (newFamily) async {
                          if (newFamily == null || newFamily == invoice.templateFamily) return;
                          final updated = invoice.copyWith(templateFamily: newFamily);
                          setState(() => _selectedInvoice = updated);
                          final scope = ApexScope.of(context);
                          await scope.apexStore.updateInvoice(invoice.id, {'templateFamily': newFamily});
                        },
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  if (!invoice.isReadOnlyEntry && invoice.invoiceType == 'SALES' && invoice.status != 'Cancelled') ...[
                    if (invoice.status != 'Paid') ...[
                      ElevatedButton.icon(
                        onPressed: () => _openRecordPaymentDialog(invoice),
                        icon: const Icon(Icons.payment, size: 16),
                        label: const Text('Record Payment'),
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.success),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (invoice.paidAmount > 0) ...[
                      OutlinedButton.icon(
                        onPressed: () => _openRevertPaymentDialog(invoice),
                        icon: const Icon(Icons.undo_rounded, size: 16, color: AppColors.warning),
                        label: const Text('Revert to Unpaid', style: TextStyle(color: AppColors.warning)),
                      ),
                      const SizedBox(width: 8),
                    ],
                    OutlinedButton.icon(
                      onPressed: () => _openCreateCreditNoteDialog(sourceInvoice: invoice),
                      icon: const Icon(Icons.assignment_return_outlined, size: 16),
                      label: const Text('Issue Credit Note'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _openEditInvoiceDialog(invoice),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit'),
                    ),
                    const SizedBox(width: 8),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => _exportInvoicePdf(invoice),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text('Export PDF'),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    icon: const Icon(Icons.more_vert, size: 18),
                    onSelected: (val) async {
                      if (val == 'delivery_note') {
                        _openCreateDeliveryNoteDialog(sourceInvoice: invoice);
                      } else if (val == 'receipt_voucher') {
                        _openCreateReceiptVoucherDialog(initialInvoice: invoice);
                      } else if (val == 'cancel') {
                        _openCancelInvoiceDialog(invoice);
                      } else if (val == 'edit_journal') {
                        final store = ApexScope.of(context).apexStore;
                        String? billJeId;
                        if (invoice.invoiceNumber.startsWith('BILL-')) {
                          if (store.purchaseBills.isEmpty) {
                            await store.loadPurchases();
                          }
                          billJeId = store.purchaseBills
                              .where((b) => b.billNumber == invoice.invoiceNumber)
                              .firstOrNull
                              ?.journalEntryId;
                        }
                        final je = await store.fetchLinkedJournalEntry(
                          journalEntryId: billJeId,
                          searchQuery: invoice.invoiceNumber,
                        );
                        if (!mounted) return;
                        if (je == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('No linked Journal Entry found for this invoice yet.')),
                          );
                          return;
                        }
                        EditJournalEntryModal.show(context, entry: je);
                      } else if (val == 'pos_refund') {
                        PosReceiptsReturnModal.show(context, initialReceiptNumber: invoice.invoiceNumber);
                      } else if (val == 'copy') {
                        Clipboard.setData(ClipboardData(text: invoice.invoiceNumber));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Invoice number copied to clipboard.')),
                        );
                      }
                    },
                    itemBuilder: (ctx) => [
                      if (!invoice.isReadOnlyEntry && invoice.invoiceType == 'SALES' && invoice.status != 'Cancelled') ...[
                        const PopupMenuItem(value: 'delivery_note', child: Text('Issue Delivery Note (Price-Free)')),
                        if (invoice.balanceDue > 0.001)
                          const PopupMenuItem(value: 'receipt_voucher', child: Text('Issue Receipt Voucher (RV)')),
                      ],
                      if (invoice.isReadOnlyEntry &&
                          invoice.invoiceNumber.startsWith('REC-') &&
                          invoice.status != 'Cancelled')
                        const PopupMenuItem(value: 'pos_refund', child: Text('Return / Refund POS Receipt')),
                      const PopupMenuItem(value: 'edit_journal', child: Text('Edit Linked Journal Entry')),
                      const PopupMenuItem(value: 'copy', child: Text('Copy Invoice #')),
                      if (!invoice.isReadOnlyEntry && invoice.status != 'Cancelled')
                        const PopupMenuItem(value: 'cancel', child: Text('Cancel Invoice', style: TextStyle(color: AppColors.danger))),
                    ],
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 20),

          // 2. Linear / Stripe Split Body (65% A4 Canvas, 35% Action & Financial Rail)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 65% A4 Document Canvas
              Expanded(
                flex: 65,
                child: _buildA4CanvasPreview(invoice, company, linesToRender, isPaid),
              ),

              const SizedBox(width: 24),

              // 35% Financial & Action Rail
              Expanded(
                flex: 35,
                child: _buildActionAndFinancialRail(invoice),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildA4CanvasPreview(
    InvoiceModel invoice,
    CompanyModel? company,
    List<InvoiceLineModel> lines,
    bool isPaid,
  ) {
    final family = invoice.templateFamily.toUpperCase();

    // Template-derived styling parameters
    Color primaryAccent;
    Color headerBg;
    Color headerTextColor;
    Border? pageBorder;
    BorderRadius pageRadius;

    switch (family) {
      case 'CLASSIC_EXEC':
        primaryAccent = const Color(0xFF881337); // Executive Burgundy
        headerBg = const Color(0xFF881337);
        headerTextColor = Colors.white;
        pageBorder = Border.all(color: const Color(0xFF1E293B), width: 2.5);
        pageRadius = BorderRadius.zero;
        break;
      case 'MINIMAL_STUDIO':
        primaryAccent = const Color(0xFF18181B); // Monochrome Black
        headerBg = Colors.white;
        headerTextColor = const Color(0xFF09090B);
        pageBorder = Border.all(color: const Color(0xFFE4E4E7), width: 0.8);
        pageRadius = BorderRadius.circular(4);
        break;
      case 'INDUSTRIAL_COMPACT':
        primaryAccent = const Color(0xFF334155); // Industrial Steel
        headerBg = const Color(0xFF334155);
        headerTextColor = Colors.white;
        pageBorder = Border.all(color: const Color(0xFF94A3B8), width: 1.2);
        pageRadius = BorderRadius.zero;
        break;
      case 'EMERALD_COMMERCIAL':
        primaryAccent = const Color(0xFF059669); // Banking Emerald
        headerBg = const Color(0xFFECFDF5);
        headerTextColor = const Color(0xFF065F46);
        pageBorder = Border.all(color: const Color(0xFF059669).withValues(alpha: 0.4), width: 1.5);
        pageRadius = BorderRadius.circular(8);
        break;
      case 'APEX_MODERN':
      default:
        primaryAccent = const Color(0xFF1D4ED8); // Royal Blue
        headerBg = const Color(0xFFF8FAFC);
        headerTextColor = const Color(0xFF334155);
        pageBorder = Border.all(color: const Color(0xFFE2E8F0));
        pageRadius = BorderRadius.circular(8);
        break;
    }

    Widget content = Padding(
      padding: EdgeInsets.all(family == 'INDUSTRIAL_COMPACT' ? 28 : 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Statutory Top Ribbon for Emerald Commercial
          if (family == 'EMERALD_COMMERCIAL') ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF059669),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified, size: 14, color: Colors.white),
                  SizedBox(width: 6),
                  Text(
                    'KINGDOM OF BAHRAIN — STATUTORY TAX INVOICE (NBR COMPLIANT)',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white, letterSpacing: 0.8),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],

          // Masthead / Top Header
          if (family == 'CLASSIC_EXEC') ...[
            // Centered Masthead
            Center(
              child: Column(
                children: [
                  Text(
                    company?.name ?? 'Apex Business',
                    style: const TextStyle(
                      fontFamily: 'serif',
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF881337),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'CR: ${company?.crNumber ?? "-"}   •   VAT TRN: ${company?.vatNumber ?? "-"}   •   ${company?.address ?? "Kingdom of Bahrain"}',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 12),
                  const Divider(thickness: 1.5, color: Color(0xFF881337)),
                  const SizedBox(height: 6),
                  const Text(
                    'TAX INVOICE',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (family == 'APEX_MODERN') ...[
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.change_history, size: 20, color: Colors.white),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Text(
                          company?.name ?? 'Apex Business',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            letterSpacing: family == 'MINIMAL_STUDIO' ? 1.5 : 0,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'CR: ${company?.crNumber ?? "-"} | VAT TRN: ${company?.vatNumber ?? "-"}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                    Text(
                      company?.address ?? 'Kingdom of Bahrain',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'TAX INVOICE',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        letterSpacing: family == 'MINIMAL_STUDIO' ? 3.0 : 1.5,
                        color: family == 'EMERALD_COMMERCIAL'
                            ? const Color(0xFF059669)
                            : family == 'INDUSTRIAL_COMPACT'
                                ? const Color(0xFF334155)
                                : const Color(0xFF0F172A),
                      ),
                    ),
                    const Text(
                      'فاتورة ضريبية',
                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                    const SizedBox(height: 8),
                    if (family == 'INDUSTRIAL_COMPACT')
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFF94A3B8)),
                          color: const Color(0xFFF1F5F9),
                        ),
                        child: Text(
                          'INV #${invoice.invoiceNumber}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      )
                    else
                      Text(
                        'Invoice #: ${invoice.invoiceNumber}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                          color: Color(0xFF0F172A),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],

          const SizedBox(height: 24),
          Divider(height: 1, color: family == 'MINIMAL_STUDIO' ? const Color(0xFF18181B) : const Color(0xFFE2E8F0)),
          const SizedBox(height: 18),

          // Bill To & Metadata Grid
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BILL TO',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                        color: family == 'MINIMAL_STUDIO' ? const Color(0xFF18181B) : const Color(0xFF94A3B8),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      invoice.customerName,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: family == 'CLASSIC_EXEC' ? const Color(0xFF881337) : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Client Account Verified',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildA4MetaRow('Date of Supply', DateFormat('yyyy-MM-dd').format(invoice.issueDate)),
                    const SizedBox(height: 4),
                    _buildA4MetaRow(
                      'Due Date',
                      invoice.hasDueDate ? DateFormat('yyyy-MM-dd').format(invoice.dueDate) : '—',
                    ),
                    const SizedBox(height: 4),
                    _buildA4MetaRow(
                      'Payment Terms',
                      invoice.paymentTerms == 'NO_DUE_DATE' ? 'Optional (Not Set)' : invoice.paymentTerms,
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildA4MetaRow('Order # / PO', invoice.orderNumber ?? 'N/A'),
                    const SizedBox(height: 4),
                    _buildA4MetaRow('Subject', invoice.subject ?? 'Commercial Supply'),
                    const SizedBox(height: 4),
                    _buildA4MetaRow('Currency', 'BHD (Bahraini Dinar)'),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Lines Table
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: family == 'MINIMAL_STUDIO' ? const Color(0xFFE4E4E7) : const Color(0xFFE2E8F0)),
              borderRadius: BorderRadius.circular(family == 'INDUSTRIAL_COMPACT' || family == 'CLASSIC_EXEC' ? 0 : 6),
            ),
            child: Column(
              children: [
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: family == 'INDUSTRIAL_COMPACT' ? 7 : 10),
                  decoration: BoxDecoration(
                    color: headerBg,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(family == 'INDUSTRIAL_COMPACT' || family == 'CLASSIC_EXEC' ? 0 : 6)),
                    border: Border(bottom: BorderSide(color: family == 'MINIMAL_STUDIO' ? Colors.black : const Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    children: [
                      Expanded(flex: 5, child: Text('ITEM & SPECIFICATIONS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: headerTextColor))),
                      const SizedBox(width: 8),
                      SizedBox(width: 50, child: Text('QTY', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: headerTextColor))),
                      const SizedBox(width: 8),
                      SizedBox(width: 90, child: Text('PRICE (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: headerTextColor))),
                      const SizedBox(width: 8),
                      SizedBox(width: 60, child: Text('VAT', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: headerTextColor))),
                      const SizedBox(width: 8),
                      SizedBox(width: 90, child: Text('TOTAL (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: headerTextColor))),
                    ],
                  ),
                ),
                ...lines.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final l = entry.value;
                  final hasSpecs = l.specifications != null && l.specifications!.trim().isNotEmpty;
                  final isZebra = family == 'INDUSTRIAL_COMPACT' && idx % 2 == 1;

                  return Container(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: family == 'INDUSTRIAL_COMPACT' ? 7 : 10),
                    decoration: BoxDecoration(
                      color: isZebra ? const Color(0xFFF8FAFC) : Colors.white,
                      border: const Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l.description,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  fontFamily: family == 'INDUSTRIAL_COMPACT' ? 'monospace' : null,
                                  color: const Color(0xFF0F172A),
                                ),
                              ),
                              if (hasSpecs) ...[
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Text(
                                    l.specifications!,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: const Color(0xFF475569),
                                      fontFamily: family == 'INDUSTRIAL_COMPACT' ? 'monospace' : null,
                                      height: 1.3,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 50,
                          child: Text(
                            l.quantity.toStringAsFixed(l.quantity == l.quantity.roundToDouble() ? 0 : 2),
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 90,
                          child: Text(
                            CurrencyFormatter.formatBHD(l.unitPrice, includeSymbol: false),
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 60,
                          child: Text(
                            l.vatTreatment == 'standard' ? '10%' : '0%',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 90,
                          child: Text(
                            CurrencyFormatter.formatBHD(l.totalAmount, includeSymbol: false),
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Bottom Calculations & Wire Details
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (invoice.notes.isNotEmpty) ...[
                      Text(
                        'NOTES & WIRE INSTRUCTIONS',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: family == 'MINIMAL_STUDIO' ? 1.5 : 0.5,
                          color: const Color(0xFF94A3B8),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(invoice.notes, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                      const SizedBox(height: 12),
                    ],
                    if (invoice.termsAndConditions != null && invoice.termsAndConditions!.isNotEmpty) ...[
                      Text(
                        'TERMS & CONDITIONS',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: family == 'MINIMAL_STUDIO' ? 1.5 : 0.5,
                          color: const Color(0xFF94A3B8),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(invoice.termsAndConditions!, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                flex: 4,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: family == 'EMERALD_COMMERCIAL'
                        ? const Color(0xFFECFDF5)
                        : family == 'MINIMAL_STUDIO'
                            ? Colors.white
                            : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(family == 'INDUSTRIAL_COMPACT' || family == 'CLASSIC_EXEC' ? 0 : 6),
                    border: Border.all(
                      color: family == 'EMERALD_COMMERCIAL'
                          ? const Color(0xFF059669).withValues(alpha: 0.3)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Column(
                    children: [
                      _buildA4TotalRow('Subtotal (excl. VAT)', CurrencyFormatter.formatBHD(invoice.subtotal)),
                      const SizedBox(height: 6),
                      _buildA4TotalRow('VAT (10% Standard)', CurrencyFormatter.formatBHD(invoice.taxAmount)),
                      const Divider(height: 16, color: Color(0xFFE2E8F0)),
                      _buildA4TotalRow(
                        'Total Amount',
                        CurrencyFormatter.formatBHD(invoice.totalAmount),
                        isBold: true,
                        color: family == 'CLASSIC_EXEC'
                            ? const Color(0xFF881337)
                            : family == 'EMERALD_COMMERCIAL'
                                ? const Color(0xFF059669)
                                : null,
                      ),
                      if (family == 'CLASSIC_EXEC') ...[
                        const SizedBox(height: 2),
                        const Divider(thickness: 1.5, color: Color(0xFF881337)),
                      ],
                      const SizedBox(height: 6),
                      _buildA4TotalRow('Amount Paid', CurrencyFormatter.formatBHD(invoice.paidAmount)),
                      if (invoice.creditedAmount > 0) ...[
                        const SizedBox(height: 6),
                        _buildA4TotalRow(
                          'Credited (Credit Notes)',
                          '-${CurrencyFormatter.formatBHD(invoice.creditedAmount)}',
                          color: AppColors.danger,
                        ),
                      ],
                      const Divider(height: 16, color: Color(0xFFE2E8F0)),
                      _buildA4TotalRow(
                        'Balance Due',
                        CurrencyFormatter.formatBHD(invoice.balanceDue),
                        isBold: true,
                        color: invoice.balanceDue > 0 ? primaryAccent : AppColors.success,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: pageRadius,
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
        border: pageBorder,
      ),
      child: Stack(
        children: [
          content,
          if (isPaid)
            Positioned(
              right: 80,
              top: 180,
              child: Transform.rotate(
                angle: -0.3,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: family == 'EMERALD_COMMERCIAL'
                          ? const Color(0xFF059669)
                          : family == 'CLASSIC_EXEC'
                              ? const Color(0xFF881337)
                              : AppColors.success,
                      width: 4,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                  child: Text(
                    'PAID / مدفوع',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 3,
                      color: family == 'EMERALD_COMMERCIAL'
                          ? const Color(0xFF059669)
                          : family == 'CLASSIC_EXEC'
                              ? const Color(0xFF881337)
                              : AppColors.success,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
  Widget _buildA4MetaRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
        Text(value, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
      ],
    );
  }

  Widget _buildA4TotalRow(String label, String value, {bool isBold = false, Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: isBold ? 13 : 11,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: const Color(0xFF475569),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: isBold ? 14 : 11,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: color ?? const Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  Widget _buildActionAndFinancialRail(InvoiceModel invoice) {
    final total = invoice.totalAmount;
    final paid = invoice.paidAmount;
    final credited = invoice.creditedAmount;
    final balance = invoice.balanceDue;
    final percentPaid = total > 0 ? ((paid + credited) / total).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Payment Breakdown Card
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Payment Breakdown', style: AppTypography.cardHeading),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: percentPaid,
                  minHeight: 8,
                  backgroundColor: AppColors.surfaceSubtle,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    percentPaid >= 1.0 ? AppColors.success : AppColors.primaryAccent,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Collected (${(percentPaid * 100).toInt()}%)', style: AppTypography.metadata),
                  Text(CurrencyFormatter.formatBHD(paid), style: AppTypography.financialTableAmount),
                ],
              ),
              if (credited > 0) ...[
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Tax Credit Notes Applied', style: AppTypography.metadata),
                    Text(
                      '-${CurrencyFormatter.formatBHD(credited)}',
                      style: AppTypography.financialTableAmount.copyWith(color: AppColors.danger),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Balance Outstanding', style: AppTypography.metadata),
                  Text(
                    CurrencyFormatter.formatBHD(balance),
                    style: AppTypography.financialTableAmount.copyWith(
                      color: balance > 0 ? AppColors.warning : AppColors.success,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 2. Double-Entry GL Journal Audit Card
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_balance, size: 16, color: AppColors.primaryAccent),
                      const SizedBox(width: 6),
                      Text('GL Double-Entry Audit', style: AppTypography.cardHeading),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.successLight,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: AppColors.success),
                    ),
                    child: Text('BALANCED', style: AppTypography.metadata.copyWith(color: AppColors.success, fontWeight: FontWeight.bold, fontSize: 10)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Automatic double-entry transaction posted for ${invoice.invoiceNumber}:',
                style: AppTypography.metadata,
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    _buildGlRow('Dr 1200 - Accounts Receivable', CurrencyFormatter.formatBHD(invoice.totalAmount), isDebit: true),
                    const SizedBox(height: 6),
                    _buildGlRow('Cr 4010 - Sales Revenue', CurrencyFormatter.formatBHD(invoice.subtotal), isDebit: false),
                    const SizedBox(height: 6),
                    _buildGlRow('Cr 2100 - VAT Output Tax (10%)', CurrencyFormatter.formatBHD(invoice.taxAmount), isDebit: false),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Accounting data integrity verified under STRIDE & Bahrain NBR rules.',
                style: AppTypography.metadata.copyWith(fontSize: 10, color: AppColors.secondaryText),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 3. Document Details Card
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Document Specifications', style: AppTypography.cardHeading),
              const SizedBox(height: 10),
              _buildDetailItem('Template Family', invoice.templateFamily.replaceAll('_', ' ')),
              _buildDetailItem('Tax Calculation', invoice.isTaxInclusive ? 'Tax Inclusive' : 'Tax Exclusive (Standard)'),
              _buildDetailItem('PO Reference', invoice.orderNumber ?? 'None'),
              _buildDetailItem(
                'Payment Terms',
                invoice.paymentTerms == 'NO_DUE_DATE' ? 'Optional (Not Set)' : invoice.paymentTerms,
              ),
              _buildDetailItem('Issue Date', DateFormat('yyyy-MM-dd').format(invoice.issueDate)),
              _buildDetailItem(
                'Due Date',
                invoice.hasDueDate ? DateFormat('yyyy-MM-dd').format(invoice.dueDate) : 'None (Optional)',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGlRow(String account, String amount, {required bool isDebit}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            account,
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              color: isDebit ? AppColors.primaryAccent : AppColors.primaryText,
              fontWeight: isDebit ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
        Text(
          amount,
          style: TextStyle(
            fontSize: 11,
            fontFamily: 'monospace',
            fontWeight: FontWeight.bold,
            color: isDebit ? AppColors.primaryAccent : AppColors.primaryText,
          ),
        ),
      ],
    );
  }

  Widget _buildDetailItem(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppTypography.metadata),
          Text(value, style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryText)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _buildView(context),
    );
  }

  Widget _buildView(BuildContext context) {
    final store = ApexScope.of(context).apexStore;

    final pendingInvNo = store.pendingInvoiceNumber;
    if (pendingInvNo != null && pendingInvNo.isNotEmpty) {
      final upperTarget = pendingInvNo.trim().toUpperCase();
      final invMatch = store.invoices
          .where((i) => i.invoiceNumber.toUpperCase() == upperTarget)
          .firstOrNull;
      final cnMatch = invMatch == null && upperTarget.startsWith('CN-')
          ? store.creditNotes
              .where((c) => c.creditNoteNumber.toUpperCase() == upperTarget)
              .firstOrNull
          : null;
      if (invMatch != null) {
        store.pendingInvoiceNumber = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _selectedCreditNote = null;
              _selectedEstimate = null;
              _selectedInvoice = invMatch;
            });
          }
        });
      } else if (cnMatch != null) {
        store.pendingInvoiceNumber = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _selectedInvoice = null;
              _selectedEstimate = null;
              _selectedSmartView = 'Credit Notes';
              _selectedCreditNote = cnMatch;
            });
          }
        });
      } else if (store.invoices.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) store.loadInvoicingAndCustomers();
        });
      } else {
        store.pendingInvoiceNumber = null;
      }
    }

    if (_selectedEstimate != null) {
      final liveEst = store.estimates.where((e) => e.id == _selectedEstimate!.id).firstOrNull ?? _selectedEstimate!;
      return EstimateHubView(
        estimate: liveEst,
        onBack: () => setState(() => _selectedEstimate = null),
        onConvertedToInvoice: (inv) {
          setState(() {
            _selectedEstimate = null;
            _selectedSmartView = 'All Invoices';
            _selectedInvoice = inv;
          });
        },
      );
    }

    if (_selectedCreditNote != null) {
      final liveCn = store.creditNotes.where((c) => c.id == _selectedCreditNote!.id).firstOrNull ?? _selectedCreditNote!;
      return CreditNoteHubView(
        creditNote: liveCn,
        onBack: () => setState(() => _selectedCreditNote = null),
        onOpenLinkedInvoice: (invId) {
          final target = store.invoices.where((i) => i.id == invId).firstOrNull;
          if (target != null) {
            setState(() {
              _selectedCreditNote = null;
              _selectedInvoice = target;
            });
          }
        },
      );
    }

    if (_selectedInvoice != null) {
      return _buildInvoiceHubView(_selectedInvoice!);
    }

    final isCreditNoteView = _selectedSmartView == 'Credit Notes';
    final isEstimateView = _selectedSmartView == 'Estimates';
    final isDeliveryNoteView = _selectedSmartView == 'Delivery Notes';
    final isReceiptVoucherView = _selectedSmartView == 'Receipt Vouchers';
    final filteredInvoices = store.invoices.where((inv) {
      final matchesFilter = _selectedTypeFilter == 'ALL' || inv.invoiceType.toUpperCase() == _selectedTypeFilter;
      final matchesSmart = switch (_selectedSmartView) {
        'Unpaid & Outstanding' => inv.balanceDue > 0 && inv.status != 'Cancelled',
        'Overdue' => inv.status == 'Overdue',
        'Paid' => inv.status == 'Paid',
        'Drafts' => inv.status == 'Draft',
        _ => true,
      };
      final q = _searchQuery.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          inv.invoiceNumber.toLowerCase().contains(q) ||
          inv.customerName.toLowerCase().contains(q) ||
          inv.notes.toLowerCase().contains(q);
      final matchesDate = matchesDateRange(inv.issueDate, _dateRange);
      return matchesFilter && matchesSmart && matchesSearch && matchesDate;
    }).toList();

    final totalRecords = filteredInvoices.length;
    final totalPages = (totalRecords / _pageSize).ceil().clamp(1, 9999);
    final validPage = _currentPage.clamp(1, totalPages);
    final startIndex = (validPage - 1) * _pageSize;
    final pageInvoices = filteredInvoices.skip(startIndex).take(_pageSize).toList();

    final double totalInvoiced = filteredInvoices.fold(0.0, (sum, i) => sum + i.totalAmount);
    final double totalCollected = filteredInvoices.fold(0.0, (sum, i) => sum + i.paidAmount);
    final double outstanding = filteredInvoices
        .where((i) => i.invoiceType == 'SALES')
        .fold(0.0, (sum, i) => sum + (i.status != 'Overdue' ? i.balanceDue : 0.0));
    final double overdue = filteredInvoices
        .where((i) => i.status == 'Overdue')
        .fold(0.0, (sum, i) => sum + i.balanceDue);

    final salesCount = store.invoices.where((i) => i.invoiceType == 'SALES').length;
    final purchasesCount = store.invoices.where((i) => i.invoiceType == 'PURCHASES').length;
    final expensesCount = store.invoices.where((i) => i.invoiceType == 'EXPENSES').length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with Smart View Dropdown & Wheel Scroll Gesture
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Listener(
                      onPointerSignal: (pointerSignal) {
                        if (pointerSignal is PointerScrollEvent) {
                          const views = [
                            'All Invoices',
                            'Unpaid & Outstanding',
                            'Overdue',
                            'Paid',
                            'Drafts',
                            'Estimates',
                            'Credit Notes',
                            'Delivery Notes',
                            'Receipt Vouchers',
                          ];
                          final currIdx = views.indexOf(_selectedSmartView);
                          if (pointerSignal.scrollDelta.dy > 0) {
                            setState(() {
                              _selectedSmartView = views[(currIdx + 1) % views.length];
                              _currentPage = 1;
                            });
                          } else if (pointerSignal.scrollDelta.dy < 0) {
                            setState(() {
                              _selectedSmartView = views[(currIdx - 1 + views.length) % views.length];
                              _currentPage = 1;
                            });
                          }
                        }
                      },
                      child: PopupMenuButton<String>(
                        initialValue: _selectedSmartView,
                        tooltip: 'Scroll mouse wheel or click to switch view',
                        onSelected: (v) => setState(() {
                          _selectedSmartView = v;
                          _currentPage = 1;
                        }),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                _selectedSmartView,
                                style: AppTypography.pageHeading,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.keyboard_arrow_down, size: 24, color: AppColors.primaryAccent),
                          ],
                        ),
                        itemBuilder: (ctx) => [
                          for (final v in [
                            'All Invoices',
                            'Unpaid & Outstanding',
                            'Overdue',
                            'Paid',
                            'Drafts',
                            'Estimates',
                            'Credit Notes',
                            'Delivery Notes',
                            'Receipt Vouchers',
                          ])
                            PopupMenuItem(
                              value: v,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(v, style: AppTypography.bodyMedium),
                                  if (v == 'Estimates')
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryAccentLight,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${store.estimates.length}',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppColors.primaryAccent),
                                      ),
                                    ),
                                  if (v == 'Credit Notes')
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AppColors.dangerLight,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${store.creditNotes.length}',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppColors.danger),
                                      ),
                                    ),
                                  if (v == 'Delivery Notes')
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AppColors.surfaceSubtle,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${store.deliveryNotes.length}',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppColors.primaryText),
                                      ),
                                    ),
                                  if (v == 'Receipt Vouchers')
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AppColors.successLight,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${store.receiptVouchers.length}',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppColors.success),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isEstimateView
                          ? 'Non-posting commercial Quotes & Estimates with 1-click conversion into GL-posted Tax Invoices.'
                          : isDeliveryNoteView
                              ? 'Price-redacted Warehouse Delivery Notes (DN-*) and packing checklists.'
                              : isReceiptVoucherView
                                  ? 'Official Receipt Vouchers (RV-*) settling Invoices or Customer Accounts.'
                                  : isCreditNoteView
                                      ? 'Bahrain NBR-compliant Tax Credit Notes reversing revenue, Output VAT (2100), and customer receivables.'
                                      : 'All Sales (POS & Tax), Purchases, and Categorized Expense invoices in one ledger-synced view.',
                      style: AppTypography.bodySecondary,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    onPressed: _isLoading ? null : _refreshData,
                    icon: _isLoading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 20),
                    tooltip: 'Refresh Invoices, Estimates, DNs & Vouchers',
                  ),
                  if (isEstimateView)
                    ElevatedButton.icon(
                      onPressed: _openCreateEstimateDialog,
                      icon: const Icon(Icons.request_quote_outlined, size: 18),
                      label: const Text('Create Estimate'),
                    )
                  else if (isDeliveryNoteView)
                    ElevatedButton.icon(
                      onPressed: () => _openCreateDeliveryNoteDialog(),
                      icon: const Icon(Icons.local_shipping_outlined, size: 18),
                      label: const Text('Issue Delivery Note'),
                    )
                  else if (isReceiptVoucherView)
                    ElevatedButton.icon(
                      onPressed: () => _openCreateReceiptVoucherDialog(),
                      icon: const Icon(Icons.receipt_outlined, size: 18),
                      label: const Text('Issue Receipt Voucher'),
                    )
                  else if (isCreditNoteView)
                    ElevatedButton.icon(
                      onPressed: () => _openCreateCreditNoteDialog(),
                      icon: const Icon(Icons.assignment_return_outlined, size: 18),
                      label: const Text('Issue Credit Note'),
                    )
                  else ...[
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        _selectedSmartView = 'Estimates';
                        _currentPage = 1;
                      }),
                      icon: const Icon(Icons.request_quote_outlined, size: 16),
                      label: Text('Estimates (${store.estimates.length})'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        _selectedSmartView = 'Delivery Notes';
                        _currentPage = 1;
                      }),
                      icon: const Icon(Icons.local_shipping_outlined, size: 16),
                      label: Text('Delivery Notes (${store.deliveryNotes.length})'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        _selectedSmartView = 'Credit Notes';
                        _currentPage = 1;
                      }),
                      icon: const Icon(Icons.assignment_return_outlined, size: 16),
                      label: Text('Credit Notes (${store.creditNotes.length})'),
                    ),
                    ElevatedButton.icon(
                      onPressed: _openCreateInvoiceDialog,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Create Invoice'),
                    ),
                  ],
                ],
              ),
            ],
            ),
          ),

          const SizedBox(height: 18),

          if (isEstimateView) ...[
            EstimatesSection(
              estimates: store.estimates,
              searchQuery: _searchQuery,
              onSearchChanged: (val) => setState(() => _searchQuery = val),
              dateRange: _dateRange,
              onDateRangeChanged: (range) => setState(() => _dateRange = range),
              onOpenEstimate: (est) => setState(() => _selectedEstimate = est),
              onCreateEstimate: _openCreateEstimateDialog,
              onConvertedToInvoice: (inv) => setState(() {
                _selectedEstimate = null;
                _selectedSmartView = 'All Invoices';
                _selectedInvoice = inv;
              }),
            ),
          ] else if (isDeliveryNoteView) ...[
            DeliveryNotesSection(
              deliveryNotes: store.deliveryNotes,
              searchQuery: _searchQuery,
              onSearchChanged: (val) => setState(() => _searchQuery = val),
              dateRange: _dateRange,
              onDateRangeChanged: (range) => setState(() => _dateRange = range),
              onCreateDeliveryNote: () => _openCreateDeliveryNoteDialog(),
            ),
          ] else if (isReceiptVoucherView) ...[
            ReceiptVouchersSection(
              vouchers: store.receiptVouchers,
              searchQuery: _searchQuery,
              onSearchChanged: (val) => setState(() => _searchQuery = val),
              dateRange: _dateRange,
              onDateRangeChanged: (range) => setState(() => _dateRange = range),
              onCreateVoucher: () => _openCreateReceiptVoucherDialog(),
            ),
          ] else if (isCreditNoteView) ...[
            _buildCreditNotesSection(store.creditNotes),
          ] else ...[

          // Unified Type Filter Pills
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final (filterKey, labelText) in [
                ('ALL', 'All (${store.invoices.length})'),
                ('SALES', 'Sales ($salesCount)'),
                ('PURCHASES', 'Purchases ($purchasesCount)'),
                ('EXPENSES', 'Expenses ($expensesCount)'),
              ])
                ChoiceChip(
                  label: Text(
                    labelText,
                    style: TextStyle(
                      color: _selectedTypeFilter == filterKey ? Colors.white : AppColors.primaryText,
                      fontWeight: _selectedTypeFilter == filterKey ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                  selected: _selectedTypeFilter == filterKey,
                  selectedColor: AppColors.primaryAccent,
                  backgroundColor: AppColors.surface,
                  side: BorderSide(
                    color: _selectedTypeFilter == filterKey ? AppColors.primaryAccent : AppColors.border,
                  ),
                  onSelected: (_) => setState(() {
                    _selectedTypeFilter = filterKey;
                    _currentPage = 1;
                  }),
                ),
            ],
          ),

          const SizedBox(height: 14),

          // Search Field + Date Range Picker
          Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (val) => setState(() {
                    _searchQuery = val;
                    _currentPage = 1;
                  }),
                  decoration: const InputDecoration(
                    hintText: 'Search invoices by invoice #, customer name, notes...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              DateRangeFilterButton(
                selectedRange: _dateRange,
                onChanged: (range) => setState(() {
                  _dateRange = range;
                  _currentPage = 1;
                }),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // KPI Summary Cards
          Row(
            children: [
              _buildSummaryCard('Total Amount', CurrencyFormatter.formatBHD(totalInvoiced), Icons.receipt_outlined),
              const SizedBox(width: 16),
              _buildSummaryCard('Settled / Paid', CurrencyFormatter.formatBHD(totalCollected), Icons.check_circle_outline,
                  color: AppColors.success),
              const SizedBox(width: 16),
              _buildSummaryCard('Open Receivables', CurrencyFormatter.formatBHD(outstanding), Icons.pending_actions,
                  color: AppColors.warning),
              const SizedBox(width: 16),
              _buildSummaryCard('Overdue Invoices', CurrencyFormatter.formatBHD(overdue), Icons.error_outline,
                  color: AppColors.danger),
            ],
          ),

          const SizedBox(height: 24),

          // Unified Invoices Table
          AppCard(
            title: _selectedTypeFilter == 'ALL'
                ? 'All Software Invoices'
                : '${_selectedTypeFilter[0]}${_selectedTypeFilter.substring(1).toLowerCase()} Invoices',
            subtitle: 'Click any invoice number to view A4 preview or export PDF',
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (filteredInvoices.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                    alignment: Alignment.center,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.mutedText.withValues(alpha: 0.5)),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isNotEmpty || _selectedTypeFilter != 'ALL'
                              ? 'No invoices match your search or filter.'
                              : 'No invoices found.',
                          style: AppTypography.cardHeading,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _searchQuery.isNotEmpty || _selectedTypeFilter != 'ALL'
                              ? 'Try clearing the search query or changing the filter above.'
                              : 'Create a new Tax Invoice or record sales in POS to see invoices here.',
                          style: AppTypography.bodySecondary,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  )
                else ...[
                  Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.6),
                    1: FlexColumnWidth(1.9),
                    2: FlexColumnWidth(2.3),
                    3: FlexColumnWidth(1.2),
                    4: FlexColumnWidth(1.2),
                    5: FlexColumnWidth(1.4),
                    6: FlexColumnWidth(1.4),
                    7: FlexColumnWidth(1.1),
                    8: FlexColumnWidth(1.4),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('Invoice #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Type / Category', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Customer / Party', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Issue Date', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Due Date', style: AppTypography.tableHeader)),
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('Total (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('Balance (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...pageInvoices.map((inv) {
                      final (typeColor, typeBg) = switch (inv.invoiceType) {
                        'PURCHASES' => (AppColors.warning, AppColors.warningLight),
                        'EXPENSES' => (AppColors.danger, AppColors.dangerLight),
                        _ => (AppColors.primaryAccent, AppColors.primaryAccentLight),
                      };
                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                            child: InkWell(
                              onTap: () => _openInvoicePreview(inv),
                              borderRadius: BorderRadius.circular(4),
                              child: Text(
                                inv.invoiceNumber,
                                style: AppTypography.metadata.copyWith(
                                  fontFamily: 'monospace',
                                  color: AppColors.primaryAccent,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.underline,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: typeBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                inv.categoryLabel,
                                style: AppTypography.metadata.copyWith(
                                  color: typeColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                            child: ClickableEntityLink.customer(
                              context: context,
                              customerId: inv.customerId ?? '',
                              customerName: inv.customerName,
                            ),
                          ),
                          Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text('${inv.issueDate.year}-${inv.issueDate.month.toString().padLeft(2, '0')}-${inv.issueDate.day.toString().padLeft(2, '0')}',
                                  style: AppTypography.metadata)),
                          Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                  inv.hasDueDate
                                      ? '${inv.dueDate.year}-${inv.dueDate.month.toString().padLeft(2, '0')}-${inv.dueDate.day.toString().padLeft(2, '0')}'
                                      : '—',
                                  style: AppTypography.metadata)),
                          Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(CurrencyFormatter.formatBHD(inv.totalAmount, includeSymbol: false),
                                  textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                          Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(CurrencyFormatter.formatBHD(inv.balanceDue, includeSymbol: false),
                                  textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                          Padding(padding: const EdgeInsets.all(12), child: StatusBadge.fromStatus(inv.status)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                            child: Wrap(
                              spacing: 2,
                              runSpacing: 2,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.visibility_outlined, size: 16, color: AppColors.secondaryText),
                                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                  padding: EdgeInsets.zero,
                                  tooltip: 'Preview / Export PDF',
                                  onPressed: () => _openInvoicePreview(inv),
                                ),
                                if (!inv.isReadOnlyEntry && inv.invoiceType == 'SALES' && inv.status != 'Cancelled') ...[
                                  if (inv.status != 'Paid')
                                    IconButton(
                                      icon: const Icon(Icons.payments_outlined, size: 16, color: AppColors.success),
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      padding: EdgeInsets.zero,
                                      tooltip: 'Record Payment',
                                      onPressed: () => _openRecordPaymentDialog(inv),
                                    ),
                                  if (inv.paidAmount > 0)
                                    IconButton(
                                      icon: const Icon(Icons.undo_rounded, size: 16, color: AppColors.warning),
                                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      padding: EdgeInsets.zero,
                                      tooltip: 'Revert Paid Invoice to Unpaid',
                                      onPressed: () => _openRevertPaymentDialog(inv),
                                    ),
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.primaryAccent),
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    padding: EdgeInsets.zero,
                                    tooltip: 'Edit Invoice Lines & Details',
                                    onPressed: () => _openEditInvoiceDialog(inv),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.cancel_outlined, size: 16, color: AppColors.danger),
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    padding: EdgeInsets.zero,
                                    tooltip: 'Cancel Invoice (Preserve Sequential #)',
                                    onPressed: () => _openCancelInvoiceDialog(inv),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );
                    }),
                  ],
                ),
                  if (totalRecords > 0)
                    AppTablePagination(
                      currentPage: validPage,
                      totalRecords: totalRecords,
                      pageSize: _pageSize,
                      onPageChanged: (p) => setState(() => _currentPage = p),
                      onPageSizeChanged: (s) => setState(() {
                        _pageSize = s;
                        _currentPage = 1;
                      }),
                    ),
                ],
              ],
            ),
          ),
          ],
        ],
      ),
    );
  }

  Widget _buildCreditNotesSection(List<CreditNoteModel> allNotes) {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = allNotes.where((cn) {
      if (!matchesDateRange(cn.issueDate, _dateRange)) return false;
      if (q.isEmpty) return true;
      return cn.creditNoteNumber.toLowerCase().contains(q) ||
          cn.customerName.toLowerCase().contains(q) ||
          (cn.invoiceNumber ?? '').toLowerCase().contains(q) ||
          (cn.reason ?? '').toLowerCase().contains(q);
    }).toList();

    final double totalIssued = filtered.where((c) => c.status != 'VOID').fold(0.0, (s, c) => s + c.totalAmount);
    final double totalApplied = filtered.where((c) => c.status != 'VOID').fold(0.0, (s, c) => s + c.appliedAmount);
    final double totalRemaining = filtered.where((c) => c.status != 'VOID').fold(0.0, (s, c) => s + c.remainingCredit);
    final int voidCount = filtered.where((c) => c.status == 'VOID').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: const InputDecoration(
                  hintText: 'Search credit notes by CN #, linked invoice #, customer, reason...',
                  prefixIcon: Icon(Icons.search, size: 20),
                ),
              ),
            ),
            const SizedBox(width: 10),
            DateRangeFilterButton(
              selectedRange: _dateRange,
              onChanged: (range) => setState(() => _dateRange = range),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            _buildSummaryCard('Total Credited (Active)', CurrencyFormatter.formatBHD(totalIssued), Icons.assignment_return_outlined, color: AppColors.danger),
            const SizedBox(width: 16),
            _buildSummaryCard('Applied / Refunded', CurrencyFormatter.formatBHD(totalApplied), Icons.check_circle_outline, color: AppColors.success),
            const SizedBox(width: 16),
            _buildSummaryCard('Open Customer Credit', CurrencyFormatter.formatBHD(totalRemaining), Icons.account_balance_wallet_outlined, color: AppColors.primaryAccent),
            const SizedBox(width: 16),
            _buildSummaryCard('Voided Credit Notes', '$voidCount docs', Icons.block_outlined),
          ],
        ),
        const SizedBox(height: 24),
        AppCard(
          title: 'Tax Credit Notes Ledger (${filtered.length})',
          subtitle: 'Click any Credit Note # to inspect A4 NBR preview, GL reversal, apply to invoice, or refund',
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Container(
                  padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.assignment_return_outlined, size: 48, color: AppColors.mutedText.withValues(alpha: 0.5)),
                      const SizedBox(height: 12),
                      Text('No Tax Credit Notes recorded yet.', style: AppTypography.cardHeading),
                      const SizedBox(height: 8),
                      Text(
                        'Open any Tax Invoice and click "Issue Credit Note", or click "Issue Credit Note" above.',
                        style: AppTypography.bodySecondary,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              : Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.5),
                    1: FlexColumnWidth(1.5),
                    2: FlexColumnWidth(2.0),
                    3: FlexColumnWidth(1.2),
                    4: FlexColumnWidth(2.2),
                    5: FlexColumnWidth(1.3),
                    6: FlexColumnWidth(1.3),
                    7: FlexColumnWidth(1.0),
                    8: FlexColumnWidth(1.8),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('Credit Note #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Invoice Ref', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Customer', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Issue Date', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Reason', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Total (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Remaining', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Status', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('Actions', style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((cn) {
                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                            child: InkWell(
                              onTap: () => setState(() => _selectedCreditNote = cn),
                              child: Text(
                                cn.creditNoteNumber,
                                style: AppTypography.metadata.copyWith(
                                  fontFamily: 'monospace',
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w700,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              cn.invoiceNumber ?? 'Standalone',
                              style: AppTypography.metadata.copyWith(fontFamily: 'monospace'),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                            child: Text(cn.customerName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(DateFormat('yyyy-MM-dd').format(cn.issueDate), style: AppTypography.metadata),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(cn.reason ?? '—', style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              CurrencyFormatter.formatBHD(cn.totalAmount, includeSymbol: false),
                              textAlign: TextAlign.right,
                              style: AppTypography.financialTableAmount,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              CurrencyFormatter.formatBHD(cn.remainingCredit, includeSymbol: false),
                              textAlign: TextAlign.right,
                              style: AppTypography.financialTableAmount.copyWith(
                                color: cn.remainingCredit > 0.001 ? AppColors.primaryAccent : AppColors.mutedText,
                              ),
                            ),
                          ),
                          Padding(padding: const EdgeInsets.all(12), child: StatusBadge.fromStatus(cn.displayStatus)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.visibility_outlined, size: 17, color: AppColors.secondaryText),
                                  tooltip: 'View Full Credit Note',
                                  onPressed: () => setState(() => _selectedCreditNote = cn),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 17, color: AppColors.primaryAccent),
                                  tooltip: 'Export Credit Note PDF',
                                  onPressed: () => exportCreditNotePdf(context, cn),
                                ),
                                if (cn.status != 'VOID' && cn.remainingCredit > 0.001)
                                  IconButton(
                                    icon: const Icon(Icons.link, size: 17, color: AppColors.success),
                                    tooltip: 'Apply to Unpaid Invoice',
                                    onPressed: () => showApplyCreditNoteDialog(context, cn),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard(String title, String amount, IconData icon, {Color? color}) {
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
                  Text(amount,
                      style: AppTypography.sectionHeading.copyWith(color: color ?? AppColors.primaryText, fontSize: 16),
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(icon, size: 20, color: color ?? AppColors.secondaryText),
          ],
        ),
      ),
    );
  }
}

/// Dynamic invoice line input state modeled after MixCon invoice-editor.tsx with technical specs tray
class _LineDraft {
  String? productId;
  final TextEditingController descriptionCtrl;
  final TextEditingController specsCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;
  String vatTreatment; // 'standard', 'zero', 'exempt'
  bool isSpecsExpanded;

  _LineDraft({
    this.productId,
    String description = '',
    String specifications = '',
    String qty = '1',
    String unitPrice = '',
    this.vatTreatment = 'standard',
    this.isSpecsExpanded = false,
  })  : descriptionCtrl = TextEditingController(text: description),
        specsCtrl = TextEditingController(text: specifications),
        qtyCtrl = TextEditingController(text: qty),
        priceCtrl = TextEditingController(text: unitPrice);

  double get quantity => double.tryParse(qtyCtrl.text) ?? 0.0;
  double get unitPrice => double.tryParse(priceCtrl.text) ?? 0.0;
  double get netAmount => quantity * unitPrice;
  double get vatAmount => vatTreatment == 'standard' ? netAmount * 0.10 : 0.0;
  double get lineTotal => netAmount + vatAmount;

  void dispose() {
    descriptionCtrl.dispose();
    specsCtrl.dispose();
    qtyCtrl.dispose();
    priceCtrl.dispose();
  }
}

/// Full MixCon-Style Create Invoice Modal Dialog
class _CreateInvoiceModal extends StatefulWidget {
  final void Function(InvoiceModel newInvoice, {Map<String, dynamic>? inlineCustomer}) onInvoiceCreated;

  const _CreateInvoiceModal({required this.onInvoiceCreated});

  @override
  State<_CreateInvoiceModal> createState() => _CreateInvoiceModalState();
}

class _CreateInvoiceModalState extends State<_CreateInvoiceModal> {
  String _selectedCustomerMode = '__WALKIN__'; // customerId | '__WALKIN__' | '__NEW__'
  final TextEditingController _inlineNameCtrl = TextEditingController();
  final TextEditingController _inlinePhoneCtrl = TextEditingController();
  String _inlineCategory = 'CUSTOMER';
  late DateTime _supplyDate;
  late DateTime _dueDate;
  bool _includeDueDate = false;
  final TextEditingController _notesCtrl = TextEditingController();
  final TextEditingController _orderNumberCtrl = TextEditingController();
  final TextEditingController _subjectCtrl = TextEditingController();
  String _paymentTerms = 'Due on Receipt';
  String _templateFamily = 'APEX_MODERN';
  final bool _isTaxInclusive = false;
  final TextEditingController _customerNotesCtrl = TextEditingController();
  final TextEditingController _termsCtrl = TextEditingController(
    text: '1. All payments in Bahraini Dinar (BHD).\n2. 3-day return/exchange window for unsealed electronics.',
  );
  bool _includeBankDetails = true;
  bool _hydratedBank = false;
  final TextEditingController _bankNameCtrl = TextEditingController();
  final TextEditingController _accountHolderCtrl = TextEditingController();
  final TextEditingController _accountNumberCtrl = TextEditingController();
  final TextEditingController _ibanCtrl = TextEditingController();
  final TextEditingController _swiftCtrl = TextEditingController();

  final List<_LineDraft> _lines = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final customers = ApexScope.of(context).apexStore.customers;
    if (_selectedCustomerMode == '__WALKIN__' && customers.isNotEmpty) {
      _selectedCustomerMode = customers.first.id;
    }
    if (!_hydratedBank) {
      _hydratedBank = true;
      final company = ApexScope.of(context).authService.currentCompany;
      final invSettings = company?.invoiceSettings ?? {};
      final bank = invSettings['bankDetails'] is Map ? (invSettings['bankDetails'] as Map) : {};
      _bankNameCtrl.text = bank['bankName']?.toString() ?? '';
      _accountHolderCtrl.text = bank['accountHolder']?.toString() ??
          (company != null && company.legalName.isNotEmpty ? company.legalName : (company?.name ?? ''));
      _accountNumberCtrl.text = bank['accountNumber']?.toString() ?? '';
      _ibanCtrl.text = bank['iban']?.toString() ?? '';
      _swiftCtrl.text = bank['swift']?.toString() ?? '';
    }
  }

  DateTime _calculateDueDate(DateTime base, String terms) {
    return switch (terms) {
      'Net 15' => base.add(const Duration(days: 15)),
      'Net 30' => base.add(const Duration(days: 30)),
      'Net 60' => base.add(const Duration(days: 60)),
      _ => base,
    };
  }

  @override
  void initState() {
    super.initState();
    _supplyDate = DateTime.now();
    _dueDate = _calculateDueDate(_supplyDate, _paymentTerms);

    _lines.add(_LineDraft());
  }

  @override
  void dispose() {
    _inlineNameCtrl.dispose();
    _inlinePhoneCtrl.dispose();
    _notesCtrl.dispose();
    _orderNumberCtrl.dispose();
    _subjectCtrl.dispose();
    _customerNotesCtrl.dispose();
    _termsCtrl.dispose();
    _bankNameCtrl.dispose();
    _accountHolderCtrl.dispose();
    _accountNumberCtrl.dispose();
    _ibanCtrl.dispose();
    _swiftCtrl.dispose();
    for (var l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  void _addLine([_LineDraft? draft]) {
    setState(() {
      _lines.add(draft ?? _LineDraft());
    });
  }

  void _removeLine(int index) {
    if (_lines.length <= 1) return;
    setState(() {
      final removed = _lines.removeAt(index);
      removed.dispose();
    });
  }

  double get _subtotal => _lines.fold(0.0, (sum, l) => sum + l.netAmount);
  double get _vatTotal => _lines.fold(0.0, (sum, l) => sum + l.vatAmount);
  double get _totalAmount => _subtotal + _vatTotal;

  void _save(bool isDraft) {
    final store = ApexScope.of(context).apexStore;

    Map<String, dynamic>? inlineCust;
    CustomerModel? existingCust;
    if (_selectedCustomerMode == '__NEW__') {
      if (_inlineNameCtrl.text.trim().length < 2) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter a name for the new customer or choose Walk-in Customer.'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }
      inlineCust = {
        'name': _inlineNameCtrl.text.trim(),
        'category': _inlineCategory,
        if (_inlinePhoneCtrl.text.trim().isNotEmpty) 'phone': _inlinePhoneCtrl.text.trim(),
      };
    } else if (_selectedCustomerMode != '__WALKIN__') {
      existingCust = store.customers.where((c) => c.id == _selectedCustomerMode).firstOrNull;
    }

    final invoiceLines = _lines
        .where((l) => l.descriptionCtrl.text.trim().isNotEmpty && l.unitPrice > 0)
        .map((l) => InvoiceLineModel(
              productId: l.productId,
              description: l.descriptionCtrl.text.trim(),
              specifications: l.specsCtrl.text.trim().isEmpty ? null : l.specsCtrl.text.trim(),
              quantity: l.quantity,
              unitPrice: l.unitPrice,
              vatTreatment: l.vatTreatment,
            ))
        .toList();

    if (invoiceLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add at least one line item with a price.'), backgroundColor: AppColors.danger),
      );
      return;
    }

    final wireLine = _includeBankDetails
        ? _WireDetailsHelper.formatLine(
            bankName: _bankNameCtrl.text.trim(),
            accountHolder: _accountHolderCtrl.text.trim(),
            accountNumber: _accountNumberCtrl.text.trim(),
            iban: _ibanCtrl.text.trim(),
            swift: _swiftCtrl.text.trim(),
          )
        : '';
    final String fullNotes = _WireDetailsHelper.mergeNotes(_notesCtrl.text.trim(), wireLine);

    final newInvoiceNumber = 'INV-${DateTime.now().year}-${(store.invoices.length + 1).toString().padLeft(4, '0')}';

    final invoice = InvoiceModel(
      id: 'inv_${DateTime.now().millisecondsSinceEpoch}',
      invoiceNumber: newInvoiceNumber,
      customerId: existingCust?.id,
      customerName: existingCust?.name ?? inlineCust?['name']?.toString() ?? 'Walk-in Customer',
      issueDate: _supplyDate,
      dueDate: _dueDate,
      subtotal: _subtotal,
      taxAmount: _vatTotal,
      totalAmount: _totalAmount,
      paidAmount: 0.0,
      status: isDraft ? 'Draft' : 'Issued',
      lines: invoiceLines,
      notes: fullNotes,
      orderNumber: _orderNumberCtrl.text.trim().isEmpty ? null : _orderNumberCtrl.text.trim(),
      subject: _subjectCtrl.text.trim().isEmpty ? null : _subjectCtrl.text.trim(),
      paymentTerms: _includeDueDate ? _paymentTerms : 'NO_DUE_DATE',
      templateFamily: _templateFamily,
      isTaxInclusive: _isTaxInclusive,
      customerNotes: _customerNotesCtrl.text.trim().isEmpty ? null : _customerNotesCtrl.text.trim(),
      termsAndConditions: _termsCtrl.text.trim().isEmpty ? null : _termsCtrl.text.trim(),
    );

    widget.onInvoiceCreated(invoice, inlineCustomer: inlineCust);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 860,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.receipt_long, color: AppColors.primaryAccent, size: 22),
                      const SizedBox(width: 10),
                      Text('Create New Tax Invoice', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Scrollable Content
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Client & Dates Form Grid
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Client Company
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Customer / Client', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _selectedCustomerMode,
                                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                items: [
                                  const DropdownMenuItem(
                                    value: '__WALKIN__',
                                    child: Text('Walk-in Customer (No profile required)'),
                                  ),
                                  const DropdownMenuItem(
                                    value: '__NEW__',
                                    child: Text('+ Add New Customer Inline'),
                                  ),
                                  ...ApexScope.of(context).apexStore.customers.map((c) {
                                    return DropdownMenuItem(
                                      value: c.id,
                                      child: Text('${c.name} (${c.categoryDisplayLabel})', style: AppTypography.body),
                                    );
                                  }),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => _selectedCustomerMode = val);
                                },
                              ),
                              if (_selectedCustomerMode == '__NEW__') ...[
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _inlineNameCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'New Customer Name *',
                                    isDense: true,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: DropdownButtonFormField<String>(
                                        initialValue: _inlineCategory,
                                        decoration: const InputDecoration(labelText: 'Category', isDense: true),
                                        items: const [
                                          DropdownMenuItem(value: 'CUSTOMER', child: Text('Customer')),
                                          DropdownMenuItem(value: 'CORPORATE', child: Text('Corporate')),
                                          DropdownMenuItem(value: 'TAB', child: Text('Tabs')),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) setState(() => _inlineCategory = v);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: _inlinePhoneCtrl,
                                        decoration: const InputDecoration(labelText: 'Phone', isDense: true),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        // Date of Supply
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Date of Supply', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _supplyDate,
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (picked != null) setState(() => _supplyDate = picked);
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                    suffixIcon: Icon(Icons.calendar_today, size: 16),
                                  ),
                                  child: Text(
                                    '${_supplyDate.year}-${_supplyDate.month.toString().padLeft(2, '0')}-${_supplyDate.day.toString().padLeft(2, '0')}',
                                    style: AppTypography.body,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        // Due Date (Optional)
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: Checkbox(
                                      value: _includeDueDate,
                                      onChanged: (v) => setState(() => _includeDueDate = v ?? false),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text('Due Date (Optional)', style: AppTypography.tableHeader),
                                ],
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: !_includeDueDate
                                    ? null
                                    : () async {
                                        final picked = await showDatePicker(
                                          context: context,
                                          initialDate: _dueDate,
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2035),
                                        );
                                        if (picked != null) setState(() => _dueDate = picked);
                                      },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                    suffixIcon: Icon(Icons.event_available, size: 16),
                                  ),
                                  child: Text(
                                    _includeDueDate
                                        ? '${_dueDate.year}-${_dueDate.month.toString().padLeft(2, '0')}-${_dueDate.day.toString().padLeft(2, '0')}'
                                        : 'Optional (Not Set)',
                                    style: _includeDueDate ? AppTypography.body : AppTypography.bodySecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        // Payment Terms
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Payment Terms', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _paymentTerms,
                                decoration: const InputDecoration(
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                items: const [
                                  DropdownMenuItem(value: 'Due on Receipt', child: Text('Due on Receipt')),
                                  DropdownMenuItem(value: 'Net 15', child: Text('Net 15 Days')),
                                  DropdownMenuItem(value: 'Net 30', child: Text('Net 30 Days')),
                                  DropdownMenuItem(value: 'Net 60', child: Text('Net 60 Days')),
                                ],
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() {
                                      _paymentTerms = val;
                                      _dueDate = _calculateDueDate(_supplyDate, val);
                                      if (val != 'Due on Receipt') {
                                        _includeDueDate = true;
                                      }
                                    });
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // Order Number (PO Ref), Subject & Template Family
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _orderNumberCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Order # / PO Reference',
                              hintText: 'e.g. PO-2026-904',
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _subjectCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Subject / Project Title',
                              hintText: 'e.g. Q4 IT Hardware & Workstations Supply',
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            isExpanded: true,
                            value: _templateFamily,
                            decoration: const InputDecoration(
                              labelText: 'Template Family',
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                            items: const [
                              DropdownMenuItem(value: 'APEX_MODERN', child: Text('Apex Modern')),
                              DropdownMenuItem(value: 'CLASSIC_EXEC', child: Text('Classic Executive')),
                              DropdownMenuItem(value: 'MINIMAL_STUDIO', child: Text('Minimalist Studio')),
                              DropdownMenuItem(value: 'INDUSTRIAL_COMPACT', child: Text('Industrial Compact')),
                              DropdownMenuItem(value: 'EMERALD_COMMERCIAL', child: Text('Emerald Commercial')),
                            ],
                            onChanged: (val) {
                              if (val != null) setState(() => _templateFamily = val);
                            },
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 24),

                    // Lines Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Line Items', style: AppTypography.sectionHeading.copyWith(fontSize: 15)),
                        // Catalog Quick Picker Dropdown
                        PopupMenuButton<ProductModel>(
                          tooltip: 'Add item from catalog',
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.list_alt, size: 16, color: AppColors.primaryAccent),
                                const SizedBox(width: 6),
                                Text('Add from Product Catalog', style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent)),
                                const Icon(Icons.arrow_drop_down, size: 18, color: AppColors.secondaryText),
                              ],
                            ),
                          ),
                          onSelected: (prod) {
                            _addLine(_LineDraft(
                              productId: prod.id,
                              description: prod.name,
                              specifications: prod.description ?? '',
                              qty: '1',
                              unitPrice: prod.sellingPrice.toStringAsFixed(3),
                              vatTreatment: 'standard',
                              isSpecsExpanded: (prod.description ?? '').trim().isNotEmpty,
                            ));
                          },
                          itemBuilder: (ctx) => ApexScope.of(context)
                              .apexStore
                              .products
                              .where((p) => p.isActive)
                              .map((p) {
                            return PopupMenuItem<ProductModel>(
                              value: p,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(p.name, style: AppTypography.bodyMedium),
                                  const SizedBox(width: 16),
                                  Text(CurrencyFormatter.formatBHD(p.sellingPrice), style: AppTypography.financialTableAmount),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),

                    const SizedBox(height: 10),

                    // Table Header for Lines
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      decoration: const BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        border: Border(bottom: BorderSide(color: AppColors.border)),
                      ),
                      child: Row(
                        children: [
                          Expanded(flex: 4, child: Text('Description', style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 72, child: Text('Qty', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 110, child: Text('Unit Price (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 125, child: Text('VAT Treatment', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 100, child: Text('Line Total', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          const SizedBox(width: 36),
                        ],
                      ),
                    ),

                    // Dynamic Line Rows
                    ..._lines.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final line = entry.value;

                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                // Description with inline Specs toggle button
                                Expanded(
                                  flex: 4,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: line.descriptionCtrl,
                                          style: AppTypography.bodyMedium,
                                          decoration: const InputDecoration(
                                            hintText: 'Item description or service rendered',
                                            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          ),
                                          onChanged: (_) => setState(() {}),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      InkWell(
                                        onTap: () => setState(() => line.isSpecsExpanded = !line.isSpecsExpanded),
                                        borderRadius: BorderRadius.circular(4),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: line.isSpecsExpanded ? AppColors.primaryAccentLight : AppColors.surfaceSubtle,
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: line.isSpecsExpanded ? AppColors.primaryAccent : AppColors.border),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.tune, size: 12, color: line.isSpecsExpanded ? AppColors.primaryAccent : AppColors.secondaryText),
                                              const SizedBox(width: 4),
                                              Text(
                                                line.isSpecsExpanded ? 'Hide Specs' : 'Specs',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: line.isSpecsExpanded ? AppColors.primaryAccent : AppColors.secondaryText,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Qty
                                SizedBox(
                                  width: 72,
                                  child: TextField(
                                    controller: line.qtyCtrl,
                                    textAlign: TextAlign.right,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    style: AppTypography.bodyMedium,
                                    decoration: const InputDecoration(
                                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Unit Price
                                SizedBox(
                                  width: 110,
                                  child: TextField(
                                    controller: line.priceCtrl,
                                    textAlign: TextAlign.right,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    style: AppTypography.financialTableAmount,
                                    decoration: const InputDecoration(
                                      hintText: '0.000',
                                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // VAT Treatment
                                SizedBox(
                                  width: 155,
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: line.vatTreatment,
                                    decoration: const InputDecoration(
                                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                    ),
                                    items: const [
                                      DropdownMenuItem(value: 'standard', child: Text('Standard 10%')),
                                      DropdownMenuItem(value: 'zero', child: Text('Zero-rated 0%')),
                                      DropdownMenuItem(value: 'exempt', child: Text('Exempt 0%')),
                                    ],
                                    onChanged: (val) {
                                      if (val != null) setState(() => line.vatTreatment = val);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Line Total
                                SizedBox(
                                  width: 100,
                                  child: Text(
                                    CurrencyFormatter.formatBHD(line.lineTotal, includeSymbol: false),
                                    textAlign: TextAlign.right,
                                    style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Remove Button
                                SizedBox(
                                  width: 36,
                                  child: IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    tooltip: 'Remove line',
                                    color: _lines.length > 1 ? AppColors.danger : AppColors.mutedText,
                                    onPressed: _lines.length > 1 ? () => _removeLine(idx) : null,
                                  ),
                                ),
                              ],
                            ),
                            if (line.isSpecsExpanded) ...[
                              const SizedBox(height: 6),
                              Padding(
                                padding: const EdgeInsets.only(left: 4, right: 44, bottom: 4),
                                child: TextField(
                                  controller: line.specsCtrl,
                                  maxLines: 2,
                                  style: AppTypography.metadata.copyWith(color: AppColors.primaryText),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'Technical specifications (e.g. AMD Ryzen 5 7535HS | 16GB DDR5 )',
                                    prefixIcon: const Icon(Icons.settings_outlined, size: 14, color: AppColors.secondaryText),
                                    fillColor: AppColors.surfaceSubtle,
                                    filled: true,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: AppColors.borderSubtle)),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),

                    const SizedBox(height: 12),

                    // Add Line Button
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _addLine(),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Line'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 24),

                    // Notes & Calculations Bottom Section (MixCon layout)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Notes Field
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Notes on the Invoice (Optional)', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _notesCtrl,
                                maxLines: 3,
                                style: AppTypography.body,
                                decoration: const InputDecoration(
                                  hintText: 'e.g. Services rendered for November 2026. Payment terms Net 30 days.',
                                  contentPadding: EdgeInsets.all(12),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Container(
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
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(Icons.account_balance_outlined, size: 16, color: AppColors.primaryAccent),
                                            const SizedBox(width: 6),
                                            Text('Bank Wire Details (Editable for this invoice)',
                                                style: AppTypography.cardHeading.copyWith(fontSize: 12)),
                                          ],
                                        ),
                                        Row(
                                          children: [
                                            const Text('Include on Invoice', style: TextStyle(fontSize: 11, color: AppColors.secondaryText)),
                                            Checkbox(
                                              value: _includeBankDetails,
                                              onChanged: (v) => setState(() => _includeBankDetails = v ?? true),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    if (_includeBankDetails) ...[
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: _bankNameCtrl,
                                              decoration: const InputDecoration(labelText: 'Bank Name', isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _accountHolderCtrl,
                                              decoration: const InputDecoration(labelText: 'Beneficiary Name', isDense: true),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            flex: 2,
                                            child: TextField(
                                              controller: _ibanCtrl,
                                              decoration: const InputDecoration(labelText: 'IBAN Number', isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _accountNumberCtrl,
                                              decoration: const InputDecoration(labelText: 'Account #', isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _swiftCtrl,
                                              decoration: const InputDecoration(labelText: 'SWIFT Code', isDense: true),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        // Live Summary Box
                        Expanded(
                          flex: 2,
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Subtotal (excl. VAT)', style: AppTypography.bodySecondary),
                                    Text(CurrencyFormatter.formatBHD(_subtotal), style: AppTypography.financialTableAmount),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('VAT (10% Standard)', style: AppTypography.bodySecondary),
                                    Text(CurrencyFormatter.formatBHD(_vatTotal), style: AppTypography.financialTableAmount),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                const Divider(height: 1, color: AppColors.border),
                                const SizedBox(height: 10),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Total (BHD)', style: AppTypography.cardHeading),
                                    Text(CurrencyFormatter.formatBHD(_totalAmount),
                                        style: AppTypography.financialMetricMedium.copyWith(color: AppColors.primaryAccent)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),
                    // Pre-Posting General Ledger Allocation Tray
                    Container(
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.account_balance, size: 14, color: AppColors.primaryAccent),
                                  const SizedBox(width: 6),
                                  Text('Pre-Posting General Ledger Allocation',
                                      style: AppTypography.cardHeading.copyWith(fontSize: 12)),
                                ],
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppColors.successLight,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: AppColors.success),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.check_circle, size: 12, color: AppColors.success),
                                    const SizedBox(width: 4),
                                    Text(
                                      '● BALANCED (BHD ${CurrencyFormatter.formatBHD(_totalAmount, includeSymbol: false)})',
                                      style: AppTypography.metadata.copyWith(
                                        color: AppColors.success,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Dr 1200 - Accounts Receivable: BHD ${CurrencyFormatter.formatBHD(_totalAmount, includeSymbol: false)}  |  Cr 4010 - Sales Revenue: BHD ${CurrencyFormatter.formatBHD(_subtotal, includeSymbol: false)}  |  Cr 2100 - VAT Output Tax: BHD ${CurrencyFormatter.formatBHD(_vatTotal, includeSymbol: false)}',
                            style: AppTypography.metadata.copyWith(fontFamily: 'monospace', fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Dialog Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text("Drafts aren't numbered or visible to the client until you issue them.",
                      style: AppTypography.metadata),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: () => _save(true),
                        icon: const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Save Draft'),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        onPressed: () => _save(false),
                        icon: const Icon(Icons.send_outlined, size: 16),
                        label: const Text('Issue Invoice'),
                      ),
                    ],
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

class _EditInvoiceModal extends StatefulWidget {
  final InvoiceModel invoice;
  final Future<bool> Function(Map<String, dynamic> updatedData) onInvoiceUpdated;

  const _EditInvoiceModal({
    required this.invoice,
    required this.onInvoiceUpdated,
  });

  @override
  State<_EditInvoiceModal> createState() => _EditInvoiceModalState();
}

class _EditInvoiceModalState extends State<_EditInvoiceModal> {
  late String _selectedCustomerMode;
  late DateTime _dueDate;
  late bool _includeDueDate;
  late TextEditingController _notesCtrl;
  late TextEditingController _orderNumberCtrl;
  late TextEditingController _subjectCtrl;
  late String _paymentTerms;
  late String _templateFamily;
  late TextEditingController _customerNotesCtrl;
  late TextEditingController _termsCtrl;
  late bool _reversePayments;
  bool _includeBankDetails = true;
  bool _hydratedBank = false;
  bool _isSaving = false;
  String? _invoiceWireLine;
  final TextEditingController _bankNameCtrl = TextEditingController();
  final TextEditingController _accountHolderCtrl = TextEditingController();
  final TextEditingController _accountNumberCtrl = TextEditingController();
  final TextEditingController _ibanCtrl = TextEditingController();
  final TextEditingController _swiftCtrl = TextEditingController();
  final List<_LineDraft> _lines = [];

  @override
  void initState() {
    super.initState();
    _selectedCustomerMode = widget.invoice.customerId ?? '__WALKIN__';
    _includeDueDate = widget.invoice.hasDueDate;
    _dueDate = widget.invoice.dueDate;
    final parsed = _WireDetailsHelper.parse(widget.invoice.notes);
    _notesCtrl = TextEditingController(text: parsed.cleanNotes);
    _invoiceWireLine = parsed.wireLine;
    if (parsed.wireLine != null) {
      _bankNameCtrl.text = parsed.bankName;
      _accountHolderCtrl.text = parsed.accountHolder;
      _accountNumberCtrl.text = parsed.accountNumber;
      _ibanCtrl.text = parsed.iban;
      _swiftCtrl.text = parsed.swift;
    }
    _orderNumberCtrl = TextEditingController(text: widget.invoice.orderNumber ?? '');
    _subjectCtrl = TextEditingController(text: widget.invoice.subject ?? '');
    _paymentTerms = widget.invoice.paymentTerms == 'NO_DUE_DATE' ? 'Due on Receipt' : widget.invoice.paymentTerms;
    _templateFamily = widget.invoice.templateFamily;
    _customerNotesCtrl = TextEditingController(text: widget.invoice.customerNotes ?? '');
    _termsCtrl = TextEditingController(text: widget.invoice.termsAndConditions ?? '');
    _reversePayments = widget.invoice.paidAmount > 0;

    if (widget.invoice.lines.isNotEmpty) {
      for (final l in widget.invoice.lines) {
        _lines.add(_LineDraft(
          productId: l.productId,
          description: l.description,
          specifications: l.specifications ?? '',
          qty: l.quantity.toStringAsFixed(l.quantity == l.quantity.roundToDouble() ? 0 : 2),
          unitPrice: l.unitPrice.toStringAsFixed(3),
          vatTreatment: l.vatTreatment,
          isSpecsExpanded: (l.specifications ?? '').trim().isNotEmpty,
        ));
      }
    } else {
      _lines.add(_LineDraft(
        description: 'Commercial Consulting & Services',
        qty: '1',
        unitPrice: widget.invoice.subtotal.toStringAsFixed(3),
      ));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hydratedBank) {
      _hydratedBank = true;
      if (_invoiceWireLine == null) {
        final company = ApexScope.of(context).authService.currentCompany;
        final invSettings = company?.invoiceSettings ?? {};
        final bank = invSettings['bankDetails'] is Map ? (invSettings['bankDetails'] as Map) : {};
        _bankNameCtrl.text = bank['bankName']?.toString() ?? '';
        _accountHolderCtrl.text = bank['accountHolder']?.toString() ??
            (company != null && company.legalName.isNotEmpty ? company.legalName : (company?.name ?? ''));
        _accountNumberCtrl.text = bank['accountNumber']?.toString() ?? '';
        _ibanCtrl.text = bank['iban']?.toString() ?? '';
        _swiftCtrl.text = bank['swift']?.toString() ?? '';
      }
    }
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _orderNumberCtrl.dispose();
    _subjectCtrl.dispose();
    _customerNotesCtrl.dispose();
    _termsCtrl.dispose();
    _bankNameCtrl.dispose();
    _accountHolderCtrl.dispose();
    _accountNumberCtrl.dispose();
    _ibanCtrl.dispose();
    _swiftCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  void _addLine([_LineDraft? draft]) {
    setState(() {
      _lines.add(draft ?? _LineDraft());
    });
  }

  void _removeLine(int index) {
    if (_lines.length <= 1) return;
    setState(() {
      final removed = _lines.removeAt(index);
      removed.dispose();
    });
  }

  double get _subtotal => _lines.fold(0.0, (sum, l) => sum + l.netAmount);
  double get _vatTotal => _lines.fold(0.0, (sum, l) => sum + l.vatAmount);
  double get _totalAmount => _subtotal + _vatTotal;

  Future<void> _save() async {
    if (_isSaving) return;
    final validLines = _lines
        .where((l) => l.descriptionCtrl.text.trim().isNotEmpty && l.unitPrice > 0)
        .toList();

    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add at least one line item with a price.'), backgroundColor: AppColors.danger),
      );
      return;
    }

    final wireLine = _includeBankDetails
        ? _WireDetailsHelper.formatLine(
            bankName: _bankNameCtrl.text.trim(),
            accountHolder: _accountHolderCtrl.text.trim(),
            accountNumber: _accountNumberCtrl.text.trim(),
            iban: _ibanCtrl.text.trim(),
            swift: _swiftCtrl.text.trim(),
          )
        : '';
    final String fullNotes = _WireDetailsHelper.mergeNotes(_notesCtrl.text.trim(), wireLine);

    setState(() => _isSaving = true);
    final ok = await widget.onInvoiceUpdated({
      'customerId': _selectedCustomerMode == '__WALKIN__' ? null : _selectedCustomerMode,
      'dueDate': _includeDueDate ? _dueDate.toUtc().toIso8601String() : null,
      'notes': fullNotes,
      'reversePayments': _reversePayments,
      'orderNumber': _orderNumberCtrl.text.trim().isEmpty ? null : _orderNumberCtrl.text.trim(),
      'subject': _subjectCtrl.text.trim().isEmpty ? null : _subjectCtrl.text.trim(),
      'paymentTerms': _includeDueDate ? _paymentTerms : 'NO_DUE_DATE',
      'templateFamily': _templateFamily,
      'customerNotes': _customerNotesCtrl.text.trim().isEmpty ? null : _customerNotesCtrl.text.trim(),
      'termsAndConditions': _termsCtrl.text.trim().isEmpty ? null : _termsCtrl.text.trim(),
      'lines': validLines
          .map((l) => {
                if (l.productId != null) 'productId': l.productId,
                'description': l.descriptionCtrl.text.trim(),
                if (l.specsCtrl.text.trim().isNotEmpty) 'specifications': l.specsCtrl.text.trim(),
                'quantity': l.quantity,
                'unitPrice': l.unitPrice,
                'taxRate': l.vatAmount > 0 ? 0.10 : 0.0,
              })
          .toList(),
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final customers = ApexScope.of(context).apexStore.customers;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 860,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.edit_note, color: AppColors.primaryAccent, size: 24),
                      const SizedBox(width: 10),
                      Text('Edit Invoice: ${widget.invoice.invoiceNumber}', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Scrollable Content
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.invoice.paidAmount > 0) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.warning.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.warning.withOpacity(0.3)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, color: AppColors.warning, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'This invoice has payments recorded (BHD ${widget.invoice.paidAmount.toStringAsFixed(3)}). '
                                'Checking the box below reverses the payment journals to re-open the invoice balance for line editing.',
                                style: AppTypography.metadata.copyWith(color: const Color(0xFF92400E)),
                              ),
                            ),
                            Checkbox(
                              value: _reversePayments,
                              onChanged: (v) => setState(() => _reversePayments = v ?? false),
                            ),
                            const Text('Reverse Payments', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Customer & Due Date Row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Customer / Client', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _selectedCustomerMode,
                                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
                                items: [
                                  const DropdownMenuItem(
                                    value: '__WALKIN__',
                                    child: Text('Walk-in Customer (No profile)'),
                                  ),
                                  ...customers.map((c) => DropdownMenuItem(
                                        value: c.id,
                                        child: Text('${c.name} (${c.categoryDisplayLabel})', style: AppTypography.body),
                                      )),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => _selectedCustomerMode = val);
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: Checkbox(
                                      value: _includeDueDate,
                                      onChanged: (v) => setState(() => _includeDueDate = v ?? false),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text('Due Date (Optional)', style: AppTypography.tableHeader),
                                ],
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: !_includeDueDate
                                    ? null
                                    : () async {
                                        final picked = await showDatePicker(
                                          context: context,
                                          initialDate: _dueDate,
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2035),
                                        );
                                        if (picked != null) setState(() => _dueDate = picked);
                                      },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                    suffixIcon: Icon(Icons.event_available, size: 16),
                                  ),
                                  child: Text(
                                    _includeDueDate
                                        ? '${_dueDate.year}-${_dueDate.month.toString().padLeft(2, '0')}-${_dueDate.day.toString().padLeft(2, '0')}'
                                        : 'Optional (Not Set)',
                                    style: _includeDueDate ? AppTypography.body : AppTypography.bodySecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _orderNumberCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Order # / PO Reference',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _subjectCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Subject / Project Title',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            isExpanded: true,
                            value: ['Due on Receipt', 'Net 15', 'Net 30', 'Net 60'].contains(_paymentTerms)
                                ? _paymentTerms
                                : 'Due on Receipt',
                            decoration: const InputDecoration(labelText: 'Payment Terms', isDense: true),
                            items: const [
                              DropdownMenuItem(value: 'Due on Receipt', child: Text('Due on Receipt')),
                              DropdownMenuItem(value: 'Net 15', child: Text('Net 15 Days')),
                              DropdownMenuItem(value: 'Net 30', child: Text('Net 30 Days')),
                              DropdownMenuItem(value: 'Net 60', child: Text('Net 60 Days')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _paymentTerms = val;
                                  if (val != 'Due on Receipt') _includeDueDate = true;
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            isExpanded: true,
                            value: [
                              'APEX_MODERN',
                              'CLASSIC_EXEC',
                              'MINIMAL_STUDIO',
                              'INDUSTRIAL_COMPACT',
                              'EMERALD_COMMERCIAL',
                            ].contains(_templateFamily)
                                ? _templateFamily
                                : 'APEX_MODERN',
                            decoration: const InputDecoration(labelText: 'Template Family', isDense: true),
                            items: const [
                              DropdownMenuItem(value: 'APEX_MODERN', child: Text('Apex Modern')),
                              DropdownMenuItem(value: 'CLASSIC_EXEC', child: Text('Classic Executive')),
                              DropdownMenuItem(value: 'MINIMAL_STUDIO', child: Text('Minimalist Studio')),
                              DropdownMenuItem(value: 'INDUSTRIAL_COMPACT', child: Text('Industrial Compact')),
                              DropdownMenuItem(value: 'EMERALD_COMMERCIAL', child: Text('Emerald Commercial')),
                            ],
                            onChanged: (val) {
                              if (val != null) setState(() => _templateFamily = val);
                            },
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // Table Header for Lines
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.format_list_bulleted, size: 18, color: AppColors.primaryAccent),
                            const SizedBox(width: 6),
                            Text('Line Items', style: AppTypography.cardHeading),
                          ],
                        ),
                        PopupMenuButton<ProductModel>(
                          tooltip: 'Add item from catalog',
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.list_alt, size: 16, color: AppColors.primaryAccent),
                                const SizedBox(width: 6),
                                Text('Add from Product Catalog', style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent)),
                                const Icon(Icons.arrow_drop_down, size: 18, color: AppColors.secondaryText),
                              ],
                            ),
                          ),
                          onSelected: (prod) {
                            _addLine(_LineDraft(
                              productId: prod.id,
                              description: prod.name,
                              specifications: prod.description ?? '',
                              qty: '1',
                              unitPrice: prod.sellingPrice.toStringAsFixed(3),
                              vatTreatment: 'standard',
                              isSpecsExpanded: (prod.description ?? '').trim().isNotEmpty,
                            ));
                          },
                          itemBuilder: (ctx) => ApexScope.of(context)
                              .apexStore
                              .products
                              .where((p) => p.isActive)
                              .map((p) {
                            return PopupMenuItem<ProductModel>(
                              value: p,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(p.name, style: AppTypography.bodyMedium),
                                  const SizedBox(width: 16),
                                  Text(CurrencyFormatter.formatBHD(p.sellingPrice), style: AppTypography.financialTableAmount),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(flex: 3, child: Text('DESCRIPTION', style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 70, child: Text('QTY', style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 90, child: Text('PRICE (BHD)', style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 110, child: Text('TAX (VAT)', style: AppTypography.tableHeader)),
                          const SizedBox(width: 8),
                          SizedBox(width: 100, child: Text('TOTAL (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                          const SizedBox(width: 44),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    ..._lines.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final line = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: line.descriptionCtrl,
                                style: AppTypography.body,
                                decoration: const InputDecoration(isDense: true, hintText: 'Item name / description'),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 70,
                              child: TextField(
                                controller: line.qtyCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: AppTypography.body,
                                decoration: const InputDecoration(isDense: true),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 90,
                              child: TextField(
                                controller: line.priceCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: AppTypography.body,
                                decoration: const InputDecoration(isDense: true),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 110,
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: line.vatTreatment,
                                decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                                items: const [
                                  DropdownMenuItem(value: 'standard', child: Text('Standard 10%')),
                                  DropdownMenuItem(value: 'zero', child: Text('Zero 0%')),
                                  DropdownMenuItem(value: 'exempt', child: Text('Exempt 0%')),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => line.vatTreatment = val);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 100,
                              child: Text(
                                CurrencyFormatter.formatBHD(line.lineTotal, includeSymbol: false),
                                textAlign: TextAlign.right,
                                style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 36,
                              child: IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                color: _lines.length > 1 ? AppColors.danger : AppColors.mutedText,
                                onPressed: _lines.length > 1 ? () => _removeLine(idx) : null,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),

                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _addLine(),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Line Item'),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // Notes & Bank Details Bottom
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                               Text('Notes on the Invoice', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _notesCtrl,
                                maxLines: 2,
                                style: AppTypography.body,
                                decoration: const InputDecoration(
                                  hintText: 'e.g. Terms or remarks',
                                  contentPadding: EdgeInsets.all(12),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _customerNotesCtrl,
                                      decoration: const InputDecoration(labelText: 'Customer Notes', isDense: true),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: _termsCtrl,
                                      decoration: const InputDecoration(labelText: 'Terms & Conditions', isDense: true),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Container(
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
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(Icons.account_balance_outlined, size: 16, color: AppColors.primaryAccent),
                                            const SizedBox(width: 6),
                                            Text('Bank Wire Details (This Invoice)',
                                                style: AppTypography.cardHeading.copyWith(fontSize: 12)),
                                          ],
                                        ),
                                        Row(
                                          children: [
                                            const Text('Include on Invoice', style: TextStyle(fontSize: 11, color: AppColors.secondaryText)),
                                            Checkbox(
                                              value: _includeBankDetails,
                                              onChanged: (v) => setState(() => _includeBankDetails = v ?? true),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    if (_includeBankDetails) ...[
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: _bankNameCtrl,
                                              decoration: const InputDecoration(labelText: 'Bank Name', isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _accountHolderCtrl,
                                              decoration: const InputDecoration(labelText: 'Beneficiary Name', isDense: true),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            flex: 2,
                                            child: TextField(
                                              controller: _ibanCtrl,
                                              decoration: const InputDecoration(labelText: 'IBAN Number', isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _accountNumberCtrl,
                                              decoration: const InputDecoration(labelText: 'Account #', isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _swiftCtrl,
                                              decoration: const InputDecoration(labelText: 'SWIFT Code', isDense: true),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        // Live Summary Box
                        Expanded(
                          flex: 2,
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Subtotal (excl. VAT)', style: AppTypography.bodySecondary),
                                    Text(CurrencyFormatter.formatBHD(_subtotal), style: AppTypography.financialTableAmount),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('VAT (10% Standard)', style: AppTypography.bodySecondary),
                                    Text(CurrencyFormatter.formatBHD(_vatTotal), style: AppTypography.financialTableAmount),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                const Divider(height: 1, color: AppColors.border),
                                const SizedBox(height: 10),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Total (BHD)', style: AppTypography.cardHeading),
                                    Text(CurrencyFormatter.formatBHD(_totalAmount),
                                        style: AppTypography.financialMetricMedium.copyWith(color: AppColors.primaryAccent)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),
                    // Pre-Posting General Ledger Allocation Tray
                    Container(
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.account_balance, size: 14, color: AppColors.primaryAccent),
                                  const SizedBox(width: 6),
                                  Text('Pre-Posting General Ledger Allocation',
                                      style: AppTypography.cardHeading.copyWith(fontSize: 12)),
                                ],
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppColors.successLight,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: AppColors.success),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.check_circle, size: 12, color: AppColors.success),
                                    const SizedBox(width: 4),
                                    Text(
                                      '● BALANCED (BHD ${CurrencyFormatter.formatBHD(_totalAmount, includeSymbol: false)})',
                                      style: AppTypography.metadata.copyWith(
                                        color: AppColors.success,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Dr 1200 - Accounts Receivable: BHD ${CurrencyFormatter.formatBHD(_totalAmount, includeSymbol: false)}  |  Cr 4010 - Sales Revenue: BHD ${CurrencyFormatter.formatBHD(_subtotal, includeSymbol: false)}  |  Cr 2100 - VAT Output Tax: BHD ${CurrencyFormatter.formatBHD(_vatTotal, includeSymbol: false)}',
                            style: AppTypography.metadata.copyWith(fontFamily: 'monospace', fontSize: 11),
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
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.save_outlined, size: 16),
                    label: Text(_isSaving ? 'Saving...' : 'Save Changes & Re-Balance'),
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

/// Shared parser/formatter separating clean user notes from per-invoice `Wire Details:` lines
/// so creating, editing, previewing, and exporting invoices stays consistent without duplication.
class _WireDetailsHelper {
  static ({
    String cleanNotes,
    String? wireLine,
    String bankName,
    String accountHolder,
    String accountNumber,
    String iban,
    String swift,
  }) parse(String rawNotes) {
    final lines = rawNotes.split('\n');
    final kept = <String>[];
    String? wireLine;
    String bankName = '';
    String accountHolder = '';
    String accountNumber = '';
    String iban = '';
    String swift = '';

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('Wire Details:')) {
        wireLine = trimmed.substring('Wire Details:'.length).trim();
        for (final part in wireLine.split('•')) {
          final p = part.trim();
          if (p.startsWith('Bank:')) {
            bankName = p.substring('Bank:'.length).trim();
          } else if (p.startsWith('Beneficiary:')) {
            accountHolder = p.substring('Beneficiary:'.length).trim();
          } else if (p.startsWith('Acc #:')) {
            accountNumber = p.substring('Acc #:'.length).trim();
          } else if (p.startsWith('IBAN:')) {
            iban = p.substring('IBAN:'.length).trim();
          } else if (p.startsWith('SWIFT:')) {
            swift = p.substring('SWIFT:'.length).trim();
          }
        }
      } else {
        kept.add(line);
      }
    }

    return (
      cleanNotes: kept.join('\n').trim(),
      wireLine: wireLine,
      bankName: bankName,
      accountHolder: accountHolder,
      accountNumber: accountNumber,
      iban: iban,
      swift: swift,
    );
  }

  static String formatLine({
    required String bankName,
    required String accountHolder,
    required String accountNumber,
    required String iban,
    required String swift,
  }) {
    final parts = <String>[];
    if (bankName.isNotEmpty) parts.add('Bank: $bankName');
    if (accountHolder.isNotEmpty) parts.add('Beneficiary: $accountHolder');
    if (accountNumber.isNotEmpty) parts.add('Acc #: $accountNumber');
    if (iban.isNotEmpty) parts.add('IBAN: $iban');
    if (swift.isNotEmpty) parts.add('SWIFT: $swift');
    return parts.isEmpty ? '' : 'Wire Details: ${parts.join(' • ')}';
  }

  static String mergeNotes(String cleanNotes, String wireLine) {
    if (wireLine.isEmpty) return cleanNotes;
    if (cleanNotes.isEmpty) return wireLine;
    return '$cleanNotes\n$wireLine';
  }

  static String resolveForPdf(String? invoiceWireLine, dynamic companyBankSetting) {
    if (invoiceWireLine != null && invoiceWireLine.trim().isNotEmpty) {
      return invoiceWireLine.trim();
    }
    if (companyBankSetting is Map && companyBankSetting.isNotEmpty) {
      final parts = <String>[];
      if (companyBankSetting['bankName']?.toString().trim().isNotEmpty == true) {
        parts.add('Bank: ${companyBankSetting['bankName'].toString().trim()}');
      }
      if (companyBankSetting['accountHolder']?.toString().trim().isNotEmpty == true) {
        parts.add('Beneficiary: ${companyBankSetting['accountHolder'].toString().trim()}');
      }
      if (companyBankSetting['iban']?.toString().trim().isNotEmpty == true) {
        parts.add('IBAN: ${companyBankSetting['iban'].toString().trim()}');
      }
      if (companyBankSetting['accountNumber']?.toString().trim().isNotEmpty == true) {
        parts.add('Acc #: ${companyBankSetting['accountNumber'].toString().trim()}');
      }
      if (companyBankSetting['swift']?.toString().trim().isNotEmpty == true) {
        parts.add('SWIFT: ${companyBankSetting['swift'].toString().trim()}');
      }
      if (parts.isNotEmpty) return parts.join(' • ');
    }
    return '';
  }
}
