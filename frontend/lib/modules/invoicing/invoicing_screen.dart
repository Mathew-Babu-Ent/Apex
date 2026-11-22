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
import '../../core/widgets/status_badge.dart';
import '../../core/sync/data_refresh_notifier.dart';
import '../../widgets/clickable_entity_link.dart';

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
  String _selectedTypeFilter = 'ALL'; // ALL | SALES | PURCHASES | EXPENSES
  String _searchQuery = '';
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
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      await ApexScope.of(context).apexStore.loadInvoicingAndCustomers();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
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
            'dueDate': newInv.dueDate.toUtc().toIso8601String(),
            if (newInv.notes.isNotEmpty) 'notes': newInv.notes,
            'lines': newInv.lines
                .map((l) => {
                      'description': l.description,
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
        },
      ),
    );
  }

  void _openInvoicePreview(InvoiceModel invoice) {
    final scope = ApexScope.of(context);
    final company = scope.authService.currentCompany;
    final customer = scope.apexStore.customers.cast<CustomerModel?>().firstWhere(
          (c) => c?.name.toLowerCase() == invoice.customerName.toLowerCase(),
          orElse: () => null,
        );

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

    final companyBank = company?.invoiceSettings['bankDetails'];
    String bankWireText = 'Bank: Apex Commercial Bank • IBAN: BH00APEX00001234567890 • Currency: BHD';
    if (companyBank is Map && companyBank.isNotEmpty) {
      final parts = <String>[];
      if (companyBank['bankName']?.toString().isNotEmpty == true) parts.add('Bank: ${companyBank['bankName']}');
      if (companyBank['accountHolder']?.toString().isNotEmpty == true) parts.add('Beneficiary: ${companyBank['accountHolder']}');
      if (companyBank['iban']?.toString().isNotEmpty == true) parts.add('IBAN: ${companyBank['iban']}');
      if (companyBank['accountNumber']?.toString().isNotEmpty == true) parts.add('Acc #: ${companyBank['accountNumber']}');
      if (companyBank['swift']?.toString().isNotEmpty == true) parts.add('SWIFT: ${companyBank['swift']}');
      if (parts.isNotEmpty) bankWireText = parts.join(' • ');
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Container(
          width: 760,
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            boxShadow: const [
              BoxShadow(color: Colors.black26, blurRadius: 24, offset: Offset(0, 10)),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Modal Top Navigation Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: const BoxDecoration(
                  color: Color(0xFF1E293B),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Icon(Icons.description_outlined, color: Colors.white, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text('Tax Invoice Preview: ${invoice.invoiceNumber}',
                                style: AppTypography.cardHeading.copyWith(color: Colors.white),
                                overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                      tooltip: 'Close Preview',
                    ),
                  ],
                ),
              ),

              // Scrollable A4 Document Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(36),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header: Company Details & Invoice Title
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0F172A),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Center(
                                        child: Text('A',
                                            style: TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 20)),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(company?.name ?? 'Apex Business',
                                          style: AppTypography.sectionHeading
                                              .copyWith(color: const Color(0xFF0F172A), fontSize: 18),
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(company?.legalName ?? '',
                                    style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                Text('Commercial Registration (CR): ${company?.crNumber ?? '—'}',
                                    style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                Text('VAT TRN: ${company?.vatNumber ?? '—'}',
                                    style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                Text('Tel: ${company?.phone ?? '—'}',
                                    style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('TAX INVOICE',
                                  style: AppTypography.pageHeading.copyWith(
                                      letterSpacing: 2.0,
                                      color: const Color(0xFF1E3A8A),
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 6),
                              Text(invoice.invoiceNumber,
                                  style: AppTypography.cardHeading
                                      .copyWith(color: const Color(0xFF0F172A), fontFamily: 'monospace')),
                              const SizedBox(height: 6),
                              StatusBadge.fromStatus(invoice.status),
                            ],
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),
                      const Divider(thickness: 1.5, color: Color(0xFFCBD5E1)),
                      const SizedBox(height: 16),

                      // Billed To & Dates
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('BILLED TO (CLIENT):',
                                    style: AppTypography.tableHeader.copyWith(color: const Color(0xFF64748B))),
                                const SizedBox(height: 4),
                                Text(invoice.customerName,
                                    style: AppTypography.sectionHeading
                                        .copyWith(fontSize: 16, color: const Color(0xFF0F172A))),
                                if (customer != null) ...[
                                  Text(customer.legalName,
                                      style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                  Text('CR Number: ${customer.crNumber}',
                                      style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                  Text('VAT TRN: ${customer.vatNumber}',
                                      style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                  Text('Tel: ${customer.phone}',
                                      style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                ] else ...[
                                  Text('Commercial Client',
                                      style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                                ],
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                  'Issue Date: ${invoice.issueDate.year}-${invoice.issueDate.month.toString().padLeft(2, '0')}-${invoice.issueDate.day.toString().padLeft(2, '0')}',
                                  style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                              if (customer != null) ...[
                                const SizedBox(height: 4),
                                Text('Category: ${customer.categoryDisplayLabel}',
                                    style: AppTypography.metadata.copyWith(color: const Color(0xFF64748B))),
                              ],
                            ],
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // Itemized Table
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Table(
                          columnWidths: const {
                            0: FlexColumnWidth(4),
                            1: FlexColumnWidth(1),
                            2: FlexColumnWidth(2),
                            3: FlexColumnWidth(1.6),
                            4: FlexColumnWidth(2),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(
                                color: Color(0xFFF8FAFC),
                                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
                              ),
                              children: [
                                Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text('Description',
                                        style: AppTypography.tableHeader.copyWith(color: const Color(0xFF475569)))),
                                Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text('Qty',
                                        textAlign: TextAlign.right,
                                        style: AppTypography.tableHeader.copyWith(color: const Color(0xFF475569)))),
                                Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text('Rate (BHD)',
                                        textAlign: TextAlign.right,
                                        style: AppTypography.tableHeader.copyWith(color: const Color(0xFF475569)))),
                                Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text('VAT',
                                        textAlign: TextAlign.center,
                                        style: AppTypography.tableHeader.copyWith(color: const Color(0xFF475569)))),
                                Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text('Amount (BHD)',
                                        textAlign: TextAlign.right,
                                        style: AppTypography.tableHeader.copyWith(color: const Color(0xFF475569)))),
                              ],
                            ),
                            ...linesToRender.map((line) {
                              return TableRow(
                                decoration: const BoxDecoration(
                                    border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9)))),
                                children: [
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(line.description,
                                          style: AppTypography.bodyMedium.copyWith(color: const Color(0xFF0F172A)))),
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(line.quantity.toStringAsFixed(line.quantity % 1 == 0 ? 0 : 2),
                                          textAlign: TextAlign.right,
                                          style: AppTypography.bodyMedium.copyWith(color: const Color(0xFF0F172A)))),
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(CurrencyFormatter.formatBHD(line.unitPrice, includeSymbol: false),
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount
                                              .copyWith(color: const Color(0xFF0F172A)))),
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(
                                          line.vatTreatment == 'standard'
                                              ? '10%'
                                              : (line.vatTreatment == 'zero' ? '0%' : 'Exempt'),
                                          textAlign: TextAlign.center,
                                          style: AppTypography.metadata.copyWith(color: const Color(0xFF64748B)))),
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(CurrencyFormatter.formatBHD(line.totalAmount, includeSymbol: false),
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount
                                              .copyWith(color: const Color(0xFF0F172A), fontWeight: FontWeight.w600))),
                                ],
                              );
                            }),
                          ],
                        ),
                      ),

                      if (invoice.notes.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Notes:',
                                  style: AppTypography.cardHeading
                                      .copyWith(fontSize: 12, color: const Color(0xFF475569))),
                              const SizedBox(height: 2),
                              Text(invoice.notes,
                                  style: AppTypography.metadata.copyWith(color: const Color(0xFF334155))),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 20),

                      // Summary Calculations Box
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            width: 320,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text('Subtotal (Excl. VAT)',
                                          style: AppTypography.bodySecondary.copyWith(color: const Color(0xFF64748B)),
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(CurrencyFormatter.formatBHD(invoice.subtotal),
                                        style: AppTypography.financialTableAmount
                                            .copyWith(color: const Color(0xFF0F172A))),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text('VAT (10% Standard)',
                                          style: AppTypography.bodySecondary.copyWith(color: const Color(0xFF64748B)),
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(CurrencyFormatter.formatBHD(invoice.taxAmount),
                                        style: AppTypography.financialTableAmount
                                            .copyWith(color: const Color(0xFF0F172A))),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                const Divider(height: 1, color: Color(0xFFCBD5E1)),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text('Total Invoice Amount',
                                          style: AppTypography.cardHeading.copyWith(color: const Color(0xFF0F172A)),
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(CurrencyFormatter.formatBHD(invoice.totalAmount),
                                        style: AppTypography.financialMetricMedium
                                            .copyWith(color: const Color(0xFF1E3A8A))),
                                  ],
                                ),
                                if (invoice.balanceDue > 0) ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text('Remaining Balance Due',
                                            style: AppTypography.metadata.copyWith(color: AppColors.danger),
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(CurrencyFormatter.formatBHD(invoice.balanceDue),
                                          style: AppTypography.financialTableAmount.copyWith(color: AppColors.danger)),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // Payment Instructions Box
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Bank Wire Payment Instructions:',
                                style: AppTypography.cardHeading
                                    .copyWith(fontSize: 12, color: const Color(0xFF1E293B))),
                            const SizedBox(height: 4),
                            Text(
                                bankWireText,
                                style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom Actions Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text('Official Commercial Electronic Tax Document',
                          style: AppTypography.metadata.copyWith(color: const Color(0xFF64748B)),
                          overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 16),
                    Row(
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF334155),
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          child: const Text('Close'),
                        ),
                        if (!invoice.isReadOnlyEntry && invoice.invoiceType == 'SALES' && invoice.status != 'Cancelled') ...[
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openEditInvoiceDialog(invoice);
                            },
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Edit Invoice'),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openCancelInvoiceDialog(invoice);
                            },
                            icon: const Icon(Icons.cancel_outlined, size: 16, color: AppColors.danger),
                            label: const Text('Cancel Invoice', style: TextStyle(color: AppColors.danger)),
                          ),
                        ],
                        const SizedBox(width: 12),
                        ElevatedButton.icon(
                          onPressed: () async {
                            final scope = ApexScope.of(context);
                            final company = scope.authService.currentCompany;
                            final folder = await scope.apexStore.ensureDefaultReceiptsFolder();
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
                                        description: l.description,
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
                            if (!ctx.mounted || !mounted) return;
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('PDF saved & opened: $savedPath'),
                                backgroundColor: AppColors.success,
                              ),
                            );
                          },
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1E293B)),
                          icon: const Icon(Icons.print, size: 16, color: Colors.white),
                          label: const Text('Print / Save PDF', style: TextStyle(color: Colors.white)),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final filteredInvoices = store.invoices.where((inv) {
      final matchesFilter = _selectedTypeFilter == 'ALL' || inv.invoiceType.toUpperCase() == _selectedTypeFilter;
      final q = _searchQuery.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          inv.invoiceNumber.toLowerCase().contains(q) ||
          inv.customerName.toLowerCase().contains(q) ||
          inv.notes.toLowerCase().contains(q);
      return matchesFilter && matchesSearch;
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
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Invoices & Billing Hub', style: AppTypography.pageHeading),
                    const SizedBox(height: 4),
                    Text(
                      'All Sales (POS & Tax), Purchases, and Categorized Expense invoices in one ledger-synced view.',
                      style: AppTypography.bodySecondary,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              IconButton(
                onPressed: _isLoading ? null : _refreshData,
                icon: _isLoading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 20),
                tooltip: 'Refresh Invoices',
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _openCreateInvoiceDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Create Invoice'),
              ),
            ],
          ),

          const SizedBox(height: 18),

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

          // Search Field
          TextField(
            onChanged: (val) => setState(() {
              _searchQuery = val;
              _currentPage = 1;
            }),
            decoration: const InputDecoration(
              hintText: 'Search invoices by invoice #, customer name, notes...',
              prefixIcon: Icon(Icons.search, size: 20),
            ),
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
                              child: Text('${inv.dueDate.year}-${inv.dueDate.month.toString().padLeft(2, '0')}-${inv.dueDate.day.toString().padLeft(2, '0')}',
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
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.visibility_outlined, size: 17, color: AppColors.secondaryText),
                                  tooltip: 'Preview / Export PDF',
                                  onPressed: () => _openInvoicePreview(inv),
                                ),
                                if (!inv.isReadOnlyEntry && inv.invoiceType == 'SALES' && inv.status != 'Cancelled') ...[
                                  if (inv.status != 'Paid')
                                    IconButton(
                                      icon: const Icon(Icons.payments_outlined, size: 17, color: AppColors.success),
                                      tooltip: 'Record Payment',
                                      onPressed: () => _openRecordPaymentDialog(inv),
                                    ),
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined, size: 17, color: AppColors.primaryAccent),
                                    tooltip: 'Edit Invoice Lines & Details',
                                    onPressed: () => _openEditInvoiceDialog(inv),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.cancel_outlined, size: 17, color: AppColors.danger),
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
      ),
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

/// Dynamic invoice line input state modeled after MixCon invoice-editor.tsx
class _LineDraft {
  final TextEditingController descriptionCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;
  String vatTreatment; // 'standard', 'zero', 'exempt'

  _LineDraft({
    String description = '',
    String qty = '1',
    String unitPrice = '',
    this.vatTreatment = 'standard',
  })  : descriptionCtrl = TextEditingController(text: description),
        qtyCtrl = TextEditingController(text: qty),
        priceCtrl = TextEditingController(text: unitPrice);

  double get quantity => double.tryParse(qtyCtrl.text) ?? 0.0;
  double get unitPrice => double.tryParse(priceCtrl.text) ?? 0.0;
  double get netAmount => quantity * unitPrice;
  double get vatAmount => vatTreatment == 'standard' ? netAmount * 0.10 : 0.0;
  double get lineTotal => netAmount + vatAmount;

  void dispose() {
    descriptionCtrl.dispose();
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
  final TextEditingController _notesCtrl = TextEditingController();
  bool _includeBankDetails = true;
  bool _hydratedBank = false;
  final TextEditingController _bankNameCtrl = TextEditingController();
  final TextEditingController _accountHolderCtrl = TextEditingController();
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
      _bankNameCtrl.text = bank['bankName']?.toString() ?? 'Apex Commercial Bank';
      _accountHolderCtrl.text = bank['accountHolder']?.toString() ??
          (company != null && company.legalName.isNotEmpty ? company.legalName : (company?.name ?? ''));
      _ibanCtrl.text = bank['iban']?.toString() ?? 'BH00APEX00001234567890';
      _swiftCtrl.text = bank['swift']?.toString() ?? 'APEXBHBM';
    }
  }

  @override
  void initState() {
    super.initState();
    _supplyDate = DateTime.now();
    _dueDate = DateTime.now().add(const Duration(days: 30));

    _lines.add(_LineDraft());
  }

  @override
  void dispose() {
    _inlineNameCtrl.dispose();
    _inlinePhoneCtrl.dispose();
    _notesCtrl.dispose();
    _bankNameCtrl.dispose();
    _accountHolderCtrl.dispose();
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
              description: l.descriptionCtrl.text.trim(),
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

    String fullNotes = _notesCtrl.text.trim();
    if (_includeBankDetails) {
      final bankParts = <String>[];
      if (_bankNameCtrl.text.trim().isNotEmpty) bankParts.add('Bank: ${_bankNameCtrl.text.trim()}');
      if (_accountHolderCtrl.text.trim().isNotEmpty) bankParts.add('Beneficiary: ${_accountHolderCtrl.text.trim()}');
      if (_ibanCtrl.text.trim().isNotEmpty) bankParts.add('IBAN: ${_ibanCtrl.text.trim()}');
      if (_swiftCtrl.text.trim().isNotEmpty) bankParts.add('SWIFT: ${_swiftCtrl.text.trim()}');
      if (bankParts.isNotEmpty) {
        final bText = 'Wire Details: ${bankParts.join(' • ')}';
        fullNotes = fullNotes.isEmpty ? bText : '$fullNotes\n$bText';
      }
    }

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
                        // Due Date
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Due Date', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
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
                                    '${_dueDate.year}-${_dueDate.month.toString().padLeft(2, '0')}-${_dueDate.day.toString().padLeft(2, '0')}',
                                    style: AppTypography.body,
                                  ),
                                ),
                              ),
                            ],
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
                              description: prod.name,
                              qty: '1',
                              unitPrice: prod.sellingPrice.toStringAsFixed(3),
                              vatTreatment: 'standard',
                            ));
                          },
                          itemBuilder: (ctx) => ApexScope.of(context).apexStore.products.map((p) {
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
                        child: Row(
                          children: [
                            // Description
                            Expanded(
                              flex: 4,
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
  final void Function(Map<String, dynamic> updatedData) onInvoiceUpdated;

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
  late TextEditingController _notesCtrl;
  late bool _reversePayments;
  bool _includeBankDetails = true;
  bool _hydratedBank = false;
  final TextEditingController _bankNameCtrl = TextEditingController();
  final TextEditingController _accountHolderCtrl = TextEditingController();
  final TextEditingController _ibanCtrl = TextEditingController();
  final TextEditingController _swiftCtrl = TextEditingController();
  final List<_LineDraft> _lines = [];

  @override
  void initState() {
    super.initState();
    _selectedCustomerMode = widget.invoice.customerId ?? '__WALKIN__';
    _dueDate = widget.invoice.dueDate;
    _notesCtrl = TextEditingController(text: widget.invoice.notes);
    _reversePayments = widget.invoice.paidAmount > 0;

    if (widget.invoice.lines.isNotEmpty) {
      for (final l in widget.invoice.lines) {
        _lines.add(_LineDraft(
          description: l.description,
          qty: l.quantity.toStringAsFixed(l.quantity == l.quantity.roundToDouble() ? 0 : 2),
          unitPrice: l.unitPrice.toStringAsFixed(3),
          vatTreatment: l.vatTreatment,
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
      final company = ApexScope.of(context).authService.currentCompany;
      final invSettings = company?.invoiceSettings ?? {};
      final bank = invSettings['bankDetails'] is Map ? (invSettings['bankDetails'] as Map) : {};
      _bankNameCtrl.text = bank['bankName']?.toString() ?? 'Apex Commercial Bank';
      _accountHolderCtrl.text = bank['accountHolder']?.toString() ??
          (company != null && company.legalName.isNotEmpty ? company.legalName : (company?.name ?? ''));
      _ibanCtrl.text = bank['iban']?.toString() ?? 'BH00APEX00001234567890';
      _swiftCtrl.text = bank['swift']?.toString() ?? 'APEXBHBM';
    }
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _bankNameCtrl.dispose();
    _accountHolderCtrl.dispose();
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

  void _save() {
    final validLines = _lines
        .where((l) => l.descriptionCtrl.text.trim().isNotEmpty && l.unitPrice > 0)
        .toList();

    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add at least one line item with a price.'), backgroundColor: AppColors.danger),
      );
      return;
    }

    String fullNotes = _notesCtrl.text.trim();
    if (_includeBankDetails) {
      final bankParts = <String>[];
      if (_bankNameCtrl.text.trim().isNotEmpty) bankParts.add('Bank: ${_bankNameCtrl.text.trim()}');
      if (_accountHolderCtrl.text.trim().isNotEmpty) bankParts.add('Beneficiary: ${_accountHolderCtrl.text.trim()}');
      if (_ibanCtrl.text.trim().isNotEmpty) bankParts.add('IBAN: ${_ibanCtrl.text.trim()}');
      if (_swiftCtrl.text.trim().isNotEmpty) bankParts.add('SWIFT: ${_swiftCtrl.text.trim()}');
      if (bankParts.isNotEmpty) {
        final bText = 'Wire Details: ${bankParts.join(' • ')}';
        if (!fullNotes.contains(bText)) {
          fullNotes = fullNotes.isEmpty ? bText : '$fullNotes\n$bText';
        }
      }
    }

    widget.onInvoiceUpdated({
      'customerId': _selectedCustomerMode == '__WALKIN__' ? null : _selectedCustomerMode,
      'dueDate': _dueDate.toUtc().toIso8601String(),
      'notes': fullNotes,
      'reversePayments': _reversePayments,
      'lines': validLines
          .map((l) => {
                'description': l.descriptionCtrl.text.trim(),
                'quantity': l.quantity,
                'unitPrice': l.unitPrice,
                'taxRate': l.vatAmount > 0 ? 0.10 : 0.0,
              })
          .toList(),
    });
    Navigator.pop(context);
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
                              Text('Payment Due Date', style: AppTypography.tableHeader),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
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
                                    '${_dueDate.year}-${_dueDate.month.toString().padLeft(2, '0')}-${_dueDate.day.toString().padLeft(2, '0')}'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // Table Header for Lines
                    Row(
                      children: [
                        const Icon(Icons.format_list_bulleted, size: 18, color: AppColors.primaryAccent),
                        const SizedBox(width: 6),
                        Text('Line Items', style: AppTypography.cardHeading),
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
                                maxLines: 3,
                                style: AppTypography.body,
                                decoration: const InputDecoration(
                                  hintText: 'e.g. Terms or remarks',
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
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: const Text('Save Changes & Re-Balance'),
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
