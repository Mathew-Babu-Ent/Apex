import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_table_pagination.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';
import 'vendor_credits_widgets.dart';
import 'purchase_orders_widgets.dart';
import 'payment_vouchers_widgets.dart';

/// Purchases & Vendor Bills Page:
/// Logs expenses into the expense ledger.
/// Fully supports editable & deletable bills with 3-day restriction rules and audit logging.
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  String _activeTab = 'BILLS'; // BILLS | PURCHASE_ORDERS | VENDOR_CREDITS | PAYMENT_VOUCHERS
  String _searchQuery = '';
  DateTimeRange? _dateRange;
  String _selectedStatus = 'All';
  String _selectedPaymentSource = 'All';
  int _currentPage = 1;
  int _pageSize = 15;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshData());
  }

  Future<void> _refreshData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      await ApexScope.of(context).apexStore.loadPurchases();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _openCreateVendorCreditDialog({PurchaseBillModel? sourceBill}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => CreateVendorCreditModal(sourceBill: sourceBill),
    );
  }

  void _openCreateBillDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreatePurchaseBillModal(
        onBillCreated: (newBill) async {
          // Ensure supplier exists in PostgreSQL and obtain its UUID
          var supplierId = store.suppliers
              .where((s) => s.name.toLowerCase() == newBill.vendorCompany.toLowerCase())
              .map((s) => s.id)
              .firstOrNull;
          if (supplierId == null) {
            await store.createSupplier({
              'name': newBill.vendorCompany,
              if (newBill.vendorName.isNotEmpty) 'contactPerson': newBill.vendorName,
              if (newBill.vendorPhone.isNotEmpty) 'phone': newBill.vendorPhone,
              if (newBill.vendorEmail.contains('@')) 'email': newBill.vendorEmail,
            });
            supplierId = store.suppliers
                .where((s) => s.name.toLowerCase() == newBill.vendorCompany.toLowerCase())
                .map((s) => s.id)
                .firstOrNull;
          }
          if (supplierId == null) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Could not register supplier record.'), backgroundColor: AppColors.danger),
              );
            }
            return;
          }

          final source = newBill.status == 'Paid'
              ? (newBill.paymentSource == 'Cash' ? 'CASH' : 'BANK')
              : 'CREDIT';

          final res = await store.createPurchaseBill({
            'supplierId': supplierId,
            'billDate': newBill.billDate.toUtc().toIso8601String(),
            'dueDate': newBill.dueDate.toUtc().toIso8601String(),
            'paymentSource': source,
            if (newBill.notes.isNotEmpty) 'notes': newBill.notes,
            'items': newBill.items
                .map((it) => {
                      'description': it.description,
                      'quantity': it.quantity,
                      'unitCost': it.unitCost,
                      'taxRate': it.taxRate,
                    })
                .toList(),
          });
          if (!mounted) return;
          if (res.success) {
            SystemSound.play(SystemSoundType.click);
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Purchase Bill recorded to PostgreSQL ledger.' : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  Future<void> _openEditBillDialog(PurchaseBillModel bill) async {
    final store = ApexScope.of(context).apexStore;
    if (bill.status == 'Paid' || bill.balanceDue <= 0.001) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Bill ${bill.billNumber} is already settled.')),
      );
      return;
    }

    final amtCtrl = TextEditingController(text: bill.balanceDue.toStringAsFixed(3));
    final cashSplitCtrl = TextEditingController(text: (bill.balanceDue / 2).toStringAsFixed(3));
    final bankSplitCtrl = TextEditingController(text: (bill.balanceDue - (bill.balanceDue / 2)).toStringAsFixed(3));
    String source = 'BANK';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Pay Supplier Bill ${bill.billNumber}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: amtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Payment Amount (BHD)'),
                  onChanged: (val) {
                    final tot = double.tryParse(val) ?? 0.0;
                    if (source == 'SPLIT') {
                      setModalState(() {
                        cashSplitCtrl.text = (tot / 2).toStringAsFixed(3);
                        bankSplitCtrl.text = (tot - (tot / 2)).toStringAsFixed(3);
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: source,
                  decoration: const InputDecoration(labelText: 'Payment Source'),
                  items: const [
                    DropdownMenuItem(value: 'BANK', child: Text('Bank Transfer / BenefitPay')),
                    DropdownMenuItem(value: 'CASH', child: Text('Cash Drawer')),
                    DropdownMenuItem(value: 'SPLIT', child: Text('Split Payment (Cash + Bank)')),
                  ],
                  onChanged: (v) {
                    setModalState(() {
                      source = v ?? 'BANK';
                      final tot = double.tryParse(amtCtrl.text) ?? bill.balanceDue;
                      cashSplitCtrl.text = (tot / 2).toStringAsFixed(3);
                      bankSplitCtrl.text = (tot - (tot / 2)).toStringAsFixed(3);
                    });
                  },
                ),
                if (source == 'SPLIT') ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: cashSplitCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Cash Paid (BHD)'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: bankSplitCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Bank Paid (BHD)'),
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
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Record Payment')),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final cashAmt = source == 'SPLIT' ? double.tryParse(cashSplitCtrl.text) : null;
    final bankAmt = source == 'SPLIT' ? double.tryParse(bankSplitCtrl.text) : null;

    final res = await store.payPurchaseBill(bill.id, {
      'amount': double.tryParse(amtCtrl.text) ?? bill.balanceDue,
      'paymentSource': source,
      if (cashAmt != null) 'cashAmount': cashAmt,
      if (bankAmt != null) 'bankAmount': bankAmt,
    });
    if (!mounted) return;
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
      ),
    );
  }

  void _confirmDeleteBill(PurchaseBillModel bill) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Posted supplier bill ${bill.billNumber} is protected against deletion for audit compliance.'),
      ),
    );
  }

  void _openBillPreview(PurchaseBillModel bill) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Container(
          width: 760,
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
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
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: const BoxDecoration(
                  color: Color(0xFF1E293B),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.receipt_long_outlined, color: Colors.white, size: 20),
                        const SizedBox(width: 10),
                        Text('Purchase Bill Details - ${bill.billNumber}',
                            style: AppTypography.sectionHeading.copyWith(color: Colors.white, fontSize: 16)),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(bill.vendorCompany, style: AppTypography.pageHeading.copyWith(color: const Color(0xFF0F172A), fontSize: 20)),
                              const SizedBox(height: 4),
                              Text('Contact Person: ${bill.vendorName}', style: AppTypography.bodyMedium.copyWith(color: const Color(0xFF475569))),
                              Text('Phone: ${bill.vendorPhone} • Email: ${bill.vendorEmail}', style: AppTypography.metadata.copyWith(color: const Color(0xFF64748B))),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              StatusBadge.fromStatus(bill.status),
                              const SizedBox(height: 6),
                              Text('Payment Source: ${bill.paymentSource}', style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      const Divider(height: 1, color: Color(0xFFE2E8F0)),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Bill Date: ${bill.billDate.year}-${bill.billDate.month.toString().padLeft(2, '0')}-${bill.billDate.day.toString().padLeft(2, '0')}',
                              style: AppTypography.metadata.copyWith(color: const Color(0xFF475569))),
                          Text('Due Date: ${bill.dueDate.year}-${bill.dueDate.month.toString().padLeft(2, '0')}-${bill.dueDate.day.toString().padLeft(2, '0')}',
                              style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: const Color(0xFF0F172A))),
                        ],
                      ),
                      const SizedBox(height: 20),
                      // Line Items Table
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFE2E8F0)),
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
                                Padding(padding: EdgeInsets.all(10), child: Text('DESCRIPTION', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: Color(0xFF64748B)))),
                                Padding(padding: EdgeInsets.all(10), child: Text('QTY', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: Color(0xFF64748B)))),
                                Padding(padding: EdgeInsets.all(10), child: Text('UNIT COST', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: Color(0xFF64748B)))),
                                Padding(padding: EdgeInsets.all(10), child: Text('TOTAL', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: Color(0xFF64748B)))),
                              ],
                            ),
                            ...bill.items.map((it) {
                              return TableRow(
                                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9)))),
                                children: [
                                  Padding(padding: const EdgeInsets.all(10), child: Text(it.description, style: const TextStyle(color: Color(0xFF1E293B), fontSize: 13))),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('${it.quantity.toInt()}', textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF334155), fontSize: 13))),
                                  Padding(padding: const EdgeInsets.all(10), child: Text(CurrencyFormatter.formatBHD(it.unitCost), textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF334155), fontSize: 13))),
                                  Padding(padding: const EdgeInsets.all(10), child: Text(CurrencyFormatter.formatBHD(it.totalAmount), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0F172A), fontSize: 13))),
                                ],
                              );
                            }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      // Financial Totals
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            width: 260,
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Subtotal:', style: TextStyle(color: Color(0xFF64748B))),
                                    Text(CurrencyFormatter.formatBHD(bill.subtotal), style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('VAT Amount (10%):', style: TextStyle(color: Color(0xFF64748B))),
                                    Text(CurrencyFormatter.formatBHD(bill.taxAmount), style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
                                  ],
                                ),
                                const Divider(height: 16, color: Color(0xFFCBD5E1)),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Total Bill Amount:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A))),
                                    Text(CurrencyFormatter.formatBHD(bill.totalAmount), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.primaryAccent)),
                                  ],
                                ),
                                if (bill.creditedAmount > 0) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text('Vendor Credits Applied:', style: TextStyle(color: AppColors.danger, fontSize: 12)),
                                      Text('-${CurrencyFormatter.formatBHD(bill.creditedAmount)}', style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.danger, fontSize: 12)),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (bill.notes.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(6)),
                          child: Text('Notes: ${bill.notes}', style: const TextStyle(color: Color(0xFF475569), fontSize: 12)),
                        ),
                      ],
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
                    if (bill.status != 'Cancelled') ...[
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openCreateVendorCreditDialog(sourceBill: bill);
                        },
                        icon: const Icon(Icons.assignment_returned_outlined, size: 16),
                        label: const Text('Issue Vendor Credit'),
                      ),
                    ],
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openEditBillDialog(bill);
                      },
                      icon: const Icon(Icons.edit, size: 16),
                      label: const Text('Record Payment'),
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

  void _openCreatePoDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreatePurchaseOrderModal(
        onPoCreated: () => setState(() {
          _activeTab = 'PURCHASE_ORDERS';
          _currentPage = 1;
        }),
      ),
    );
  }

  void _openCreatePvDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreatePaymentVoucherModal(
        onCreated: () => setState(() {
          _activeTab = 'PAYMENT_VOUCHERS';
          _currentPage = 1;
        }),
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
    final double totalBilled = store.purchaseBills.fold(0.0, (sum, b) => sum + b.totalAmount);
    final double pendingAmount = store.purchaseBills
        .where((b) => b.status != 'Paid')
        .fold(0.0, (sum, b) => sum + b.balanceDue);
    final int pendingCount = store.purchaseBills.where((b) => b.status != 'Paid').length;

    final filteredBills = store.purchaseBills.where((b) {
      final matchesSearch = b.billNumber.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          b.vendorCompany.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          b.vendorName.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          b.category.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesStatus = _selectedStatus == 'All' || b.status == _selectedStatus;
      final matchesSource = _selectedPaymentSource == 'All' || b.paymentSource == _selectedPaymentSource;
      final matchesDate = matchesDateRange(b.billDate, _dateRange);
      return matchesSearch && matchesStatus && matchesSource && matchesDate;
    }).toList();

    final totalRecords = filteredBills.length;
    final totalPages = (totalRecords / _pageSize).ceil().clamp(1, 9999);
    final validPage = _currentPage.clamp(1, totalPages);
    final startIndex = (validPage - 1) * _pageSize;
    final pagedBills = filteredBills.skip(startIndex).take(_pageSize).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Purchases & Payables', style: AppTypography.pageHeading),
                    const SizedBox(height: 4),
                    Text('Incoming supplier bills and trade disbursements linked directly into the expense ledger.', style: AppTypography.bodySecondary),
                  ],
                ),
              ),
              const SizedBox(width: 12),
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
                    tooltip: 'Refresh Purchases & Vendor Credits',
                  ),
                  if (_activeTab == 'PURCHASE_ORDERS')
                    ElevatedButton.icon(
                      onPressed: _openCreatePoDialog,
                      icon: const Icon(Icons.shopping_cart_checkout_outlined, size: 18),
                      label: const Text('Create Purchase Order'),
                    )
                  else if (_activeTab == 'PAYMENT_VOUCHERS')
                    ElevatedButton.icon(
                      onPressed: _openCreatePvDialog,
                      icon: const Icon(Icons.payments_outlined, size: 18),
                      label: const Text('Issue Payment Voucher'),
                    )
                  else if (_activeTab == 'VENDOR_CREDITS')
                    ElevatedButton.icon(
                      onPressed: () => _openCreateVendorCreditDialog(),
                      icon: const Icon(Icons.assignment_returned_outlined, size: 18),
                      label: const Text('Record Vendor Credit'),
                    )
                  else ...[
                    OutlinedButton.icon(
                      onPressed: _openCreatePoDialog,
                      icon: const Icon(Icons.shopping_cart_checkout_outlined, size: 16),
                      label: const Text('New PO'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _openCreateVendorCreditDialog(),
                      icon: const Icon(Icons.assignment_returned_outlined, size: 16),
                      label: const Text('Vendor Credit'),
                    ),
                    ElevatedButton.icon(
                      onPressed: _openCreateBillDialog,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Record Purchase Bill'),
                    ),
                  ],
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Sub-View Switcher Tabs: Purchase Bills | Purchase Orders | Vendor Credits | Payment Vouchers
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text(
                  'Purchase Bills (${store.purchaseBills.length})',
                  style: TextStyle(
                    color: _activeTab == 'BILLS' ? Colors.white : AppColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected: _activeTab == 'BILLS',
                selectedColor: AppColors.primaryAccent,
                backgroundColor: AppColors.surface,
                onSelected: (_) => setState(() {
                  _activeTab = 'BILLS';
                  _currentPage = 1;
                }),
              ),
              ChoiceChip(
                label: Text(
                  'Purchase Orders (${store.purchaseOrders.length})',
                  style: TextStyle(
                    color: _activeTab == 'PURCHASE_ORDERS' ? Colors.white : AppColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected: _activeTab == 'PURCHASE_ORDERS',
                selectedColor: AppColors.primaryAccent,
                backgroundColor: AppColors.surface,
                onSelected: (_) => setState(() {
                  _activeTab = 'PURCHASE_ORDERS';
                  _currentPage = 1;
                }),
              ),
              ChoiceChip(
                label: Text(
                  'Vendor Credits (${store.vendorCredits.length})',
                  style: TextStyle(
                    color: _activeTab == 'VENDOR_CREDITS' ? Colors.white : AppColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected: _activeTab == 'VENDOR_CREDITS',
                selectedColor: AppColors.primaryAccent,
                backgroundColor: AppColors.surface,
                onSelected: (_) => setState(() {
                  _activeTab = 'VENDOR_CREDITS';
                  _currentPage = 1;
                }),
              ),
              ChoiceChip(
                label: Text(
                  'Payment Vouchers (${store.paymentVouchers.length})',
                  style: TextStyle(
                    color: _activeTab == 'PAYMENT_VOUCHERS' ? Colors.white : AppColors.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected: _activeTab == 'PAYMENT_VOUCHERS',
                selectedColor: AppColors.primaryAccent,
                backgroundColor: AppColors.surface,
                onSelected: (_) => setState(() {
                  _activeTab = 'PAYMENT_VOUCHERS';
                  _currentPage = 1;
                }),
              ),
            ],
          ),

          const SizedBox(height: 20),

          if (_activeTab == 'PURCHASE_ORDERS') ...[
            PurchaseOrdersSection(
              purchaseOrders: store.purchaseOrders,
              searchQuery: _searchQuery,
              onSearchChanged: (val) => setState(() => _searchQuery = val),
              dateRange: _dateRange,
              onDateRangeChanged: (range) => setState(() => _dateRange = range),
              onCreatePo: _openCreatePoDialog,
              onConvertedToBill: () => setState(() {
                _activeTab = 'BILLS';
                _currentPage = 1;
              }),
            ),
          ] else if (_activeTab == 'PAYMENT_VOUCHERS') ...[
            PaymentVouchersSection(
              vouchers: store.paymentVouchers,
              searchQuery: _searchQuery,
              onSearchChanged: (val) => setState(() => _searchQuery = val),
              dateRange: _dateRange,
              onDateRangeChanged: (range) => setState(() => _dateRange = range),
              onCreateVoucher: _openCreatePvDialog,
            ),
          ] else if (_activeTab == 'VENDOR_CREDITS') ...[
            _buildVendorCreditsSection(store.vendorCredits),
          ] else ...[

          // KPI Overview Cards
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Total Billed (Fiscal)',
                  amount: totalBilled,
                  comparisonPeriod: '${store.purchaseBills.length} total vendor bills recorded',
                  icon: Icons.receipt_long_outlined,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatCard(
                  title: 'Pending Disbursements',
                  amount: pendingAmount,
                  comparisonPeriod: '$pendingCount unpaid bills awaiting clearance',
                  icon: Icons.hourglass_top_outlined,
                  isNegativeAlert: pendingCount > 0,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatCard(
                  title: 'Settled Purchases',
                  amount: totalBilled - pendingAmount,
                  comparisonPeriod: 'Cleared via Bank & Cash',
                  icon: Icons.check_circle_outline,
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Search and Filters Bar
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: const InputDecoration(
                      hintText: 'Search bill #, supplier, or category...',
                      prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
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
                const SizedBox(width: 10),
                // Status Filter
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedStatus,
                      style: AppTypography.bodyMedium,
                      items: ['All', 'Paid', 'Pending', 'Overdue']
                          .map((s) => DropdownMenuItem(value: s, child: Text('Status: $s')))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedStatus = val);
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                // Source Filter (Clean strings: Bank or Cash)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedPaymentSource,
                      style: AppTypography.bodyMedium,
                      items: ['All', 'Cash', 'Bank']
                          .map((s) => DropdownMenuItem(value: s, child: Text('Payment: $s')))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedPaymentSource = val);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Purchase Bills Table
          AppCard(
            padding: EdgeInsets.zero,
            child: filteredBills.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(
                      child: Column(
                        children: [
                          Icon(Icons.inventory_2_outlined, size: 48, color: AppColors.mutedText.withValues(alpha: 0.5)),
                          const SizedBox(height: 12),
                          Text('No purchase bills match your criteria', style: AppTypography.cardHeading),
                        ],
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minWidth: math.max(960.0, constraints.maxWidth)),
                              child: Table(
                                columnWidths: const {
                                  0: FlexColumnWidth(1.8),
                                  1: FlexColumnWidth(3),
                                  2: FlexColumnWidth(1.4),
                                  3: FlexColumnWidth(1.4),
                                  4: FlexColumnWidth(1.8),
                                  5: FlexColumnWidth(1.4),
                                  6: FlexColumnWidth(1.8),
                                  7: FlexColumnWidth(1.2),
                                  8: FlexColumnWidth(1.6),
                                },
                                children: [
                                  TableRow(
                                    decoration: const BoxDecoration(
                                      color: AppColors.tableHeaderBackground,
                                      border: Border(bottom: BorderSide(color: AppColors.border)),
                                    ),
                                    children: [
                                      Padding(padding: const EdgeInsets.all(12), child: Text('BILL #', style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('SUPPLIER / VENDOR', style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('BILL DATE', style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('DUE DATE', style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('TOTAL (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('SOURCE', style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('CATEGORY', style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('STATUS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                      Padding(padding: const EdgeInsets.all(12), child: Text('ACTIONS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                    ],
                                  ),
                                  ...pagedBills.map((bill) {
                                    return TableRow(
                                      decoration: const BoxDecoration(
                                        border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                                      ),
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text(bill.billNumber, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent)),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(bill.vendorCompany, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                                              Text('${bill.vendorName} • ${bill.vendorPhone}', style: AppTypography.metadata),
                                            ],
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text('${bill.billDate.year}-${bill.billDate.month.toString().padLeft(2, '0')}-${bill.billDate.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text('${bill.dueDate.year}-${bill.dueDate.month.toString().padLeft(2, '0')}-${bill.dueDate.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text(CurrencyFormatter.formatBHD(bill.totalAmount), textAlign: TextAlign.right, style: AppTypography.financialTableAmount),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: bill.paymentSource == 'Cash' ? Colors.amber.withValues(alpha: 0.12) : AppColors.primaryAccentLight,
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              bill.paymentSource,
                                              style: AppTypography.metadata.copyWith(
                                                color: bill.paymentSource == 'Cash' ? Colors.amber.shade900 : AppColors.primaryAccent,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text(bill.category, style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Center(child: StatusBadge.fromStatus(bill.status)),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: Wrap(
                                            alignment: WrapAlignment.center,
                                            spacing: 2,
                                            runSpacing: 2,
                                            children: [
                                              IconButton(
                                                icon: const Icon(Icons.remove_red_eye_outlined, size: 16, color: AppColors.secondaryText),
                                                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                padding: EdgeInsets.zero,
                                                tooltip: 'View Bill Details',
                                                onPressed: () => _openBillPreview(bill),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.secondaryText),
                                                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                padding: EdgeInsets.zero,
                                                tooltip: 'Record Bill Payment',
                                                onPressed: () => _openEditBillDialog(bill),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.assignment_returned_outlined, size: 16, color: AppColors.primaryAccent),
                                                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                padding: EdgeInsets.zero,
                                                tooltip: 'Issue Vendor Credit',
                                                onPressed: () => _openCreateVendorCreditDialog(sourceBill: bill),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                                                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                padding: EdgeInsets.zero,
                                                tooltip: 'Delete Bill',
                                                onPressed: () => _confirmDeleteBill(bill),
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
                          );
                        },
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
                  ),
          ),
          ],
        ],
      ),
    );
  }

  Widget _buildVendorCreditsSection(List<VendorCreditModel> allCredits) {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = allCredits.where((vc) {
      if (!matchesDateRange(vc.issueDate, _dateRange)) return false;
      if (q.isEmpty) return true;
      return vc.creditNumber.toLowerCase().contains(q) ||
          vc.supplierName.toLowerCase().contains(q) ||
          (vc.billNumber ?? '').toLowerCase().contains(q) ||
          (vc.reason ?? '').toLowerCase().contains(q);
    }).toList();

    final double totalCredits = filtered.where((c) => c.status != 'VOID').fold(0.0, (s, c) => s + c.totalAmount);
    final double openCredit = filtered.where((c) => c.status != 'VOID').fold(0.0, (s, c) => s + c.remainingCredit);
    final double appliedCredit = filtered.where((c) => c.status != 'VOID').fold(0.0, (s, c) => s + c.appliedAmount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: StatCard(
                title: 'Total Vendor Credits',
                amount: totalCredits,
                comparisonPeriod: '${filtered.length} credit notes recorded',
                icon: Icons.assignment_returned_outlined,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: StatCard(
                title: 'Open Available Credit',
                amount: openCredit,
                comparisonPeriod: 'Ready to offset future bills or refund',
                icon: Icons.account_balance_wallet_outlined,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: StatCard(
                title: 'Applied / Refunded',
                amount: appliedCredit,
                comparisonPeriod: 'Settled against Accounts Payable',
                icon: Icons.check_circle_outline,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: const InputDecoration(
                    hintText: 'Search vendor credit #, supplier, linked bill #, or reason...',
                    prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                    contentPadding: EdgeInsets.symmetric(vertical: 10),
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
        ),
        const SizedBox(height: 20),
        AppCard(
          padding: EdgeInsets.zero,
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(40),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.assignment_returned_outlined, size: 48, color: AppColors.mutedText.withValues(alpha: 0.5)),
                        const SizedBox(height: 12),
                        Text('No supplier vendor credits recorded yet', style: AppTypography.cardHeading),
                      ],
                    ),
                  ),
                )
              : Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.5),
                    1: FlexColumnWidth(1.5),
                    2: FlexColumnWidth(2.2),
                    3: FlexColumnWidth(1.2),
                    4: FlexColumnWidth(2.2),
                    5: FlexColumnWidth(1.3),
                    6: FlexColumnWidth(1.3),
                    7: FlexColumnWidth(1.1),
                    8: FlexColumnWidth(1.9),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(
                        color: AppColors.tableHeaderBackground,
                        border: Border(bottom: BorderSide(color: AppColors.border)),
                      ),
                      children: [
                        Padding(padding: const EdgeInsets.all(12), child: Text('CREDIT #', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('LINKED BILL', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('SUPPLIER', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('DATE', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('REASON', style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('TOTAL (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('REMAINING', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('STATUS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                        Padding(padding: const EdgeInsets.all(12), child: Text('ACTIONS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                      ],
                    ),
                    ...filtered.map((vc) {
                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: InkWell(
                              onTap: () => showVendorCreditDetailsDialog(context, vc),
                              child: Text(
                                vc.creditNumber,
                                style: AppTypography.bodyMedium.copyWith(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primaryAccent,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(vc.billNumber ?? 'Standalone', style: AppTypography.metadata.copyWith(fontFamily: 'monospace')),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(vc.supplierName, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(DateFormat('yyyy-MM-dd').format(vc.issueDate), style: AppTypography.metadata),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(vc.reason ?? '—', style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(CurrencyFormatter.formatBHD(vc.totalAmount, includeSymbol: false), textAlign: TextAlign.right, style: AppTypography.financialTableAmount),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              CurrencyFormatter.formatBHD(vc.remainingCredit, includeSymbol: false),
                              textAlign: TextAlign.right,
                              style: AppTypography.financialTableAmount.copyWith(
                                color: vc.remainingCredit > 0.001 ? AppColors.primaryAccent : AppColors.mutedText,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Center(child: StatusBadge.fromStatus(vc.displayStatus)),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(6),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 2,
                              runSpacing: 2,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                  icon: const Icon(Icons.visibility_outlined, size: 16, color: AppColors.secondaryText),
                                  tooltip: 'View Details',
                                  onPressed: () => showVendorCreditDetailsDialog(context, vc),
                                ),
                                if (vc.status != 'VOID' && vc.remainingCredit > 0.001) ...[
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.link, size: 16, color: AppColors.primaryAccent),
                                    tooltip: 'Apply to Bill',
                                    onPressed: () => showApplyVendorCreditDialog(context, vc),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.payments_outlined, size: 16, color: AppColors.success),
                                    tooltip: 'Record Cash/Bank Refund',
                                    onPressed: () => showRefundVendorCreditDialog(context, vc),
                                  ),
                                ],
                                if (vc.status != 'VOID' && vc.appliedAmount <= 0.001)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                    icon: const Icon(Icons.block, size: 16, color: AppColors.danger),
                                    tooltip: 'Void Vendor Credit',
                                    onPressed: () => showVoidVendorCreditDialog(context, vc),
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
}

class _CreatePurchaseBillModal extends StatefulWidget {
  final Function(PurchaseBillModel newBill) onBillCreated;

  const _CreatePurchaseBillModal({required this.onBillCreated});

  @override
  State<_CreatePurchaseBillModal> createState() => _CreatePurchaseBillModalState();
}

class _CreatePurchaseBillModalState extends State<_CreatePurchaseBillModal> {
  final _vendorCompanyCtrl = TextEditingController();
  final _vendorNameCtrl = TextEditingController();
  final _vendorPhoneCtrl = TextEditingController();
  final _vendorEmailCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  String _paymentSource = 'Bank';
  String _category = 'Inventory Restock';
  String _status = 'Paid';
  String _vatTreatment = 'standard';

  final List<PurchaseBillItemModel> _items = [];

  final _itemDescCtrl = TextEditingController();
  final _itemQtyCtrl = TextEditingController();
  final _itemCostCtrl = TextEditingController();

  double get subtotal => _items.fold(0.0, (sum, it) => sum + it.netAmount);
  double get vatAmount => _items.fold(0.0, (sum, it) => sum + it.taxAmount);
  double get totalAmount => subtotal + vatAmount;

  void _addItem() {
    final desc = _itemDescCtrl.text.trim();
    final qty = double.tryParse(_itemQtyCtrl.text) ?? 1.0;
    final cost = double.tryParse(_itemCostCtrl.text) ?? 0.0;
    if (desc.isEmpty || cost <= 0) return;

    final taxRate = _vatTreatment == 'standard' ? 0.10 : 0.0;
    setState(() {
      _items.add(PurchaseBillItemModel(description: desc, quantity: qty, unitCost: cost, taxRate: taxRate));
      _itemDescCtrl.clear();
      _itemQtyCtrl.clear();
      _itemCostCtrl.clear();
    });
  }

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
                    children: const [
                      Icon(Icons.receipt_long, color: AppColors.primaryAccent),
                      SizedBox(width: 10),
                      Text('Record Purchase / Supplier Bill', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const Divider(height: 20, color: AppColors.border),

              // Vendor details
              Text('Supplier / Vendor Details', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _vendorCompanyCtrl,
                      decoration: const InputDecoration(labelText: 'Vendor Company Name *', hintText: 'e.g. Al-Hilal Supplies'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _vendorNameCtrl,
                      decoration: const InputDecoration(labelText: 'Contact Person Name', hintText: 'e.g. Ali Ahmed'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _vendorPhoneCtrl,
                      decoration: const InputDecoration(labelText: 'Phone Number', hintText: '+971 4 000 0000'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _vendorEmailCtrl,
                      decoration: const InputDecoration(labelText: 'Email Address', hintText: 'orders@vendor.com'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              Text('Payment & Expense Allocation', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _paymentSource,
                      decoration: const InputDecoration(labelText: 'Disbursement Source'),
                      items: const [
                        DropdownMenuItem(value: 'Bank', child: Text('Bank')),
                        DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                      ],
                      onChanged: (val) => setState(() => _paymentSource = val ?? _paymentSource),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _category,
                      decoration: const InputDecoration(labelText: 'Expense Category'),
                      items: const [
                        DropdownMenuItem(value: 'Inventory Restock', child: Text('Inventory Restock')),
                        DropdownMenuItem(value: 'Office & Packaging Supplies', child: Text('Office & Packaging')),
                        DropdownMenuItem(value: 'Marketing & Digital Advertising', child: Text('Marketing')),
                        DropdownMenuItem(value: 'Commercial Property Rent', child: Text('Commercial Rent')),
                      ],
                      onChanged: (val) => setState(() => _category = val ?? _category),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _status,
                      decoration: const InputDecoration(labelText: 'Bill Status'),
                      items: const [
                        DropdownMenuItem(value: 'Paid', child: Text('Paid Immediately')),
                        DropdownMenuItem(value: 'Pending', child: Text('Pending (Credit Terms)')),
                      ],
                      onChanged: (val) => setState(() => _status = val ?? _status),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              Text('Bill Line Items', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 10),

              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _itemDescCtrl,
                      decoration: const InputDecoration(hintText: 'Item / Material description', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _itemQtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: 'Qty (1)', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _itemCostCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(hintText: 'Cost BHD (0.000)', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 130,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      value: _vatTreatment,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'standard', child: Text('10% VAT')),
                        DropdownMenuItem(value: 'zero', child: Text('0% Zero')),
                        DropdownMenuItem(value: 'exempt', child: Text('0% Exempt')),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _vatTreatment = val);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _addItem,
                    style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
                    child: const Text('Add'),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(
                  children: _items.map((it) {
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(child: Text(it.description, style: AppTypography.bodyMedium)),
                          Text('${it.quantity.toInt()} × ${CurrencyFormatter.formatBHD(it.unitCost)}', style: AppTypography.metadata),
                          const SizedBox(width: 14),
                          Text(CurrencyFormatter.formatBHD(it.totalAmount), style: AppTypography.financialTableAmount),
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline, size: 16, color: AppColors.danger),
                            onPressed: () => setState(() => _items.remove(it)),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),

              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.surfaceSubtle, borderRadius: BorderRadius.circular(6)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Subtotal: ${CurrencyFormatter.formatBHD(subtotal)}  •  VAT (10%): ${CurrencyFormatter.formatBHD(vatAmount)}', style: AppTypography.metadata),
                    Text('Total: ${CurrencyFormatter.formatBHD(totalAmount)}', style: AppTypography.financialMetricMedium.copyWith(fontSize: 15)),
                  ],
                ),
              ),

              const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: _items.isEmpty
                        ? null
                        : () {
                            final store = ApexScope.of(context).apexStore;
                            final newBill = PurchaseBillModel(
                              id: 'bill_${DateTime.now().millisecondsSinceEpoch}',
                              billNumber: 'BILL-${DateTime.now().year}-${(store.purchaseBills.length + 1).toString().padLeft(4, '0')}',
                              vendorName: _vendorNameCtrl.text.trim().isEmpty ? 'Direct Supplier' : _vendorNameCtrl.text.trim(),
                              vendorCompany: _vendorCompanyCtrl.text.trim().isEmpty ? 'Commercial Supplier W.L.L.' : _vendorCompanyCtrl.text.trim(),
                              vendorPhone: _vendorPhoneCtrl.text.trim().isEmpty ? '+971 4 000 0000' : _vendorPhoneCtrl.text.trim(),
                              vendorEmail: _vendorEmailCtrl.text.trim().isEmpty ? 'info@supplier.com' : _vendorEmailCtrl.text.trim(),
                              billDate: DateTime.now(),
                              dueDate: DateTime.now().add(const Duration(days: 30)),
                              subtotal: subtotal,
                              taxAmount: vatAmount,
                              totalAmount: totalAmount,
                              paidAmount: _status == 'Paid' ? totalAmount : 0.0,
                              status: _status,
                              paymentSource: _paymentSource,
                              category: _category,
                              items: List.from(_items),
                              notes: _notesCtrl.text.trim(),
                              createdAt: DateTime.now(),
                            );

                            widget.onBillCreated(newBill);
                            Navigator.pop(context);
                          },
                    child: const Text('Save & Post to Ledger'),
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

class _EditPurchaseBillModal extends StatefulWidget {
  final PurchaseBillModel bill;
  final Function(
    String company,
    String name,
    String phone,
    String email,
    DateTime dueDate,
    String status,
    String paymentSource,
    String category,
    String notes,
  ) onSaved;

  const _EditPurchaseBillModal({required this.bill, required this.onSaved});

  @override
  State<_EditPurchaseBillModal> createState() => _EditPurchaseBillModalState();
}

class _EditPurchaseBillModalState extends State<_EditPurchaseBillModal> {
  late TextEditingController _companyCtrl;
  late TextEditingController _nameCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _emailCtrl;
  late TextEditingController _notesCtrl;
  late String _status;
  late String _paymentSource;
  late String _category;
  late DateTime _dueDate;

  @override
  void initState() {
    super.initState();
    _companyCtrl = TextEditingController(text: widget.bill.vendorCompany);
    _nameCtrl = TextEditingController(text: widget.bill.vendorName);
    _phoneCtrl = TextEditingController(text: widget.bill.vendorPhone);
    _emailCtrl = TextEditingController(text: widget.bill.vendorEmail);
    _notesCtrl = TextEditingController(text: widget.bill.notes);
    _status = widget.bill.status;
    _paymentSource = widget.bill.paymentSource;
    _category = widget.bill.category;
    _dueDate = widget.bill.dueDate;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 600,
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Edit Bill: ${widget.bill.billNumber}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const Divider(height: 20, color: AppColors.border),
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lock_outline, size: 16, color: AppColors.secondaryText),
                    const SizedBox(width: 8),
                    Text('Bill Number (${widget.bill.billNumber}) is immutable.', style: AppTypography.metadata),
                  ],
                ),
              ),
              TextField(controller: _companyCtrl, decoration: const InputDecoration(labelText: 'Vendor Company *')),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Contact Person'))),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: _phoneCtrl, decoration: const InputDecoration(labelText: 'Phone'))),
                ],
              ),
              const SizedBox(height: 10),
              TextField(controller: _emailCtrl, decoration: const InputDecoration(labelText: 'Email Address')),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _paymentSource,
                      decoration: const InputDecoration(labelText: 'Payment Source'),
                      items: const [
                        DropdownMenuItem(value: 'Bank', child: Text('Bank')),
                        DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                      ],
                      onChanged: (val) => setState(() => _paymentSource = val ?? _paymentSource),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _status,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: const [
                        DropdownMenuItem(value: 'Paid', child: Text('Paid')),
                        DropdownMenuItem(value: 'Pending', child: Text('Pending')),
                        DropdownMenuItem(value: 'Overdue', child: Text('Overdue')),
                      ],
                      onChanged: (val) => setState(() => _status = val ?? _status),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(controller: _notesCtrl, decoration: const InputDecoration(labelText: 'Notes / Memo')),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: () {
                      final comp = _companyCtrl.text.trim();
                      if (comp.isEmpty) return;
                      widget.onSaved(
                        comp,
                        _nameCtrl.text.trim(),
                        _phoneCtrl.text.trim(),
                        _emailCtrl.text.trim(),
                        _dueDate,
                        _status,
                        _paymentSource,
                        _category,
                        _notesCtrl.text.trim(),
                      );
                      Navigator.pop(context);
                    },
                    child: const Text('Save Changes'),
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
