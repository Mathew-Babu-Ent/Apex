import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import 'dart:math' as math;
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_table_pagination.dart';
import '../../../core/widgets/date_range_filter_button.dart';
import '../../../core/widgets/status_badge.dart';

/// Customer Directory, Categories (Customers / Corporates / Tabs), & Credit Tab Ledger:
/// - Removes Payment Terms field per workflow simplification.
/// - Shows live Receivables (to receive) & Payables (to pay) columns on every customer.
/// - Detailed popup inspecting customer history, open invoices, tab charges, and payment settlement.
/// - Sub-tab 1: Customer Directory (filterable by All / Customers / Corporates / Tabs).
/// - Sub-tab 2: Customer Tabs (credit tabs with quick Charge, Collect Payment & Payables actions updating 1200/2010/1010/1020).
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _searchQuery = '';
  DateTimeRange? _dateRange;
  String _selectedCategoryFilter = 'ALL'; // ALL | CUSTOMER | CORPORATE | TAB
  int _dirPage = 1;
  int _dirPageSize = 15;
  int _tabsPage = 1;
  int _tabsPageSize = 15;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showFeedback(bool success, String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _categoryPill(String category) {
    final upper = category.toUpperCase();
    final (label, color, bg) = switch (upper) {
      'CORPORATE' => ('Corporate', AppColors.primaryAccent, AppColors.primaryAccentLight),
      'TAB' => ('Tabs', AppColors.warning, AppColors.warningLight),
      _ => ('Customer', AppColors.success, AppColors.successLight),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(
        label,
        style: AppTypography.metadata.copyWith(color: color, fontWeight: FontWeight.w700, fontSize: 10.5),
      ),
    );
  }

  void _openAddCustomerModal({String defaultCategory = 'CUSTOMER'}) {
    final store = ApexScope.of(context).apexStore;
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final crCtrl = TextEditingController();
    final vatCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String selectedCategory = defaultCategory;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Add Customer Account', style: AppTypography.sectionHeading),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Categorize accounts under Customers, Corporates, or Tabs. Credit tabs track receivables automatically.',
                    style: AppTypography.bodySecondary,
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    decoration: const InputDecoration(labelText: 'Customer Category *'),
                    items: const [
                      DropdownMenuItem(value: 'CUSTOMER', child: Text('Customers (Retail / Individual)')),
                      DropdownMenuItem(value: 'CORPORATE', child: Text('Corporates (B2B / Company)')),
                      DropdownMenuItem(value: 'TAB', child: Text('Tabs (Regular Credit Tab Account)')),
                    ],
                    onChanged: (val) {
                      if (val != null) setModalState(() => selectedCategory = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Customer / Company Name *'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: phoneCtrl,
                          decoration: const InputDecoration(labelText: 'Phone Number'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: emailCtrl,
                          decoration: const InputDecoration(labelText: 'Email Address'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: crCtrl,
                          decoration: const InputDecoration(labelText: 'Commercial Reg (CR)'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: vatCtrl,
                          decoration: const InputDecoration(labelText: 'VAT Registration (TRN)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: 'Address'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final trimmed = nameCtrl.text.trim();
                if (trimmed.length < 2) {
                  _showFeedback(false, 'Customer name must be at least 2 characters.');
                  return;
                }
                Navigator.pop(ctx);
                _showFeedback(true, 'Customer "$trimmed" created.');
                store.createCustomer({
                  'name': trimmed,
                  'category': selectedCategory,
                  if (emailCtrl.text.trim().isNotEmpty) 'email': emailCtrl.text.trim(),
                  if (phoneCtrl.text.trim().isNotEmpty) 'phone': phoneCtrl.text.trim(),
                  if (crCtrl.text.trim().isNotEmpty) 'crNumber': crCtrl.text.trim(),
                  if (vatCtrl.text.trim().isNotEmpty) 'vatNumber': vatCtrl.text.trim(),
                  if (addressCtrl.text.trim().isNotEmpty) 'address': addressCtrl.text.trim(),
                  if (notesCtrl.text.trim().isNotEmpty) 'notes': notesCtrl.text.trim(),
                }).then((res) {
                  if (!res.success) {
                    _showFeedback(false, res.message);
                  }
                });
              },
              child: const Text('Save Customer'),
            ),
          ],
        ),
      ),
    );
  }

  void _openEditCustomerModal(CustomerModel customer) {
    final store = ApexScope.of(context).apexStore;
    final nameCtrl = TextEditingController(text: customer.name);
    final phoneCtrl = TextEditingController(text: customer.phone);
    final emailCtrl = TextEditingController(text: customer.email);
    final crCtrl = TextEditingController(text: customer.crNumber);
    final vatCtrl = TextEditingController(text: customer.vatNumber);
    final addressCtrl = TextEditingController(text: customer.address);
    final notesCtrl = TextEditingController(text: customer.notes);
    String category = customer.category;
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Edit Customer: ${customer.name}', style: AppTypography.sectionHeading),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: ['CUSTOMER', 'CORPORATE', 'TAB'].contains(category)
                        ? category
                        : 'CUSTOMER',
                    decoration: const InputDecoration(labelText: 'Customer Category *'),
                    items: const [
                      DropdownMenuItem(value: 'CUSTOMER', child: Text('Customers')),
                      DropdownMenuItem(value: 'CORPORATE', child: Text('Corporates')),
                      DropdownMenuItem(value: 'TAB', child: Text('Tabs')),
                    ],
                    onChanged: (val) {
                      if (val != null) setModalState(() => category = val);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Name *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Phone'))),
                      const SizedBox(width: 12),
                      Expanded(child: TextField(controller: emailCtrl, decoration: const InputDecoration(labelText: 'Email'))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: crCtrl, decoration: const InputDecoration(labelText: 'CR Number'))),
                      const SizedBox(width: 12),
                      Expanded(child: TextField(controller: vatCtrl, decoration: const InputDecoration(labelText: 'VAT TRN'))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: addressCtrl, decoration: const InputDecoration(labelText: 'Address')),
                  const SizedBox(height: 10),
                  TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'Notes')),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      setModalState(() => isSaving = true);
                      final res = await store.updateCustomer(customer.id, {
                        'name': nameCtrl.text.trim(),
                        'category': category,
                        'phone': phoneCtrl.text.trim(),
                        'email': emailCtrl.text.trim(),
                        'crNumber': crCtrl.text.trim(),
                        'vatNumber': vatCtrl.text.trim(),
                        'address': addressCtrl.text.trim(),
                        'notes': notesCtrl.text.trim(),
                      });
                      if (!ctx.mounted) return;
                      if (res.success) {
                        Navigator.pop(ctx);
                        _showFeedback(true, res.message);
                      } else {
                        setModalState(() => isSaving = false);
                        _showFeedback(false, res.message);
                      }
                    },
              child: Text(isSaving ? 'Saving...' : 'Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmArchiveCustomer(CustomerModel customer) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Archive Customer: ${customer.name}'),
        content: const Text(
          'Archive this customer from active lists while keeping historical invoices & ledger balances intact?',
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () async {
              Navigator.pop(ctx);
              final res = await store.updateCustomer(customer.id, {'isActive': false});
              _showFeedback(res.success, res.success ? '${customer.name} archived.' : res.message);
            },
            child: const Text('Archive'),
          ),
        ],
      ),
    );
  }

  /// Detailed Customer Popup showing Contact, Receivables, Payables, Invoices & Quick Ledger Actions.
  Future<void> _openCustomerDetailsPopup(CustomerModel customer) async {
    final store = ApexScope.of(context).apexStore;
    final details = await store.getCustomerDetails(customer.id);
    if (!mounted) return;

    final rawInvoices = (details?['invoices'] is List)
        ? (details!['invoices'] as List).whereType<Map<String, dynamic>>().map(InvoiceModel.fromJson).toList()
        : store.invoices.where((i) => i.customerId == customer.id).toList();
    final receivables = (details?['receivablesBalance'] as num?)?.toDouble() ?? customer.receivablesBalance;
    final payables = (details?['payablesBalance'] as num?)?.toDouble() ?? customer.payablesBalance;

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: AppColors.surface,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.account_circle_outlined, size: 26, color: AppColors.primaryAccent),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(customer.name, style: AppTypography.sectionHeading),
                                const SizedBox(width: 10),
                                _categoryPill(customer.category),
                              ],
                            ),
                            Text(
                              'Phone: ${customer.phone.isEmpty ? "—" : customer.phone} • Email: ${customer.email.isEmpty ? "—" : customer.email}',
                              style: AppTypography.metadata,
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Receivables & Payables KPI Cards
                      Row(
                        children: [
                          _buildSummaryCard(
                            'Receivables (To Receive)',
                            CurrencyFormatter.formatBHD(receivables),
                            Icons.call_received_outlined,
                            color: receivables > 0 ? AppColors.warning : AppColors.success,
                          ),
                          const SizedBox(width: 12),
                          _buildSummaryCard(
                            'Payables (To Pay)',
                            CurrencyFormatter.formatBHD(payables),
                            Icons.call_made_outlined,
                            color: payables > 0 ? AppColors.danger : AppColors.secondaryText,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Quick Ledger Actions
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ElevatedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openTabTransactionModal(customer, initialAction: 'CHARGE');
                            },
                            icon: const Icon(Icons.add_card_outlined, size: 16),
                            label: const Text('Charge Tab'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openTabTransactionModal(customer, initialAction: 'COLLECT_PAYMENT');
                            },
                            icon: const Icon(Icons.payments_outlined, size: 16),
                            label: const Text('Collect Receivable'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openTabTransactionModal(customer, initialAction: 'ADD_PAYABLE');
                            },
                            icon: const Icon(Icons.credit_card_outlined, size: 16),
                            label: const Text('Record Payable'),
                          ),
                          if (payables > 0)
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                _openTabTransactionModal(customer, initialAction: 'SETTLE_PAYABLE');
                              },
                              icon: const Icon(Icons.check_circle_outline, size: 16),
                              label: const Text('Settle Payable'),
                            ),
                        ],
                      ),

                      const SizedBox(height: 20),
                      Text('Customer Details & Tax Info', style: AppTypography.cardHeading),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.primaryBackground,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            _detailRow('CR Number', customer.crNumber.isEmpty ? '—' : customer.crNumber),
                            const SizedBox(height: 6),
                            _detailRow('VAT TRN', customer.vatNumber.isEmpty ? '—' : customer.vatNumber),
                            const SizedBox(height: 6),
                            _detailRow('Address', customer.address.isEmpty ? '—' : customer.address),
                            if (customer.notes.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              _detailRow('Notes', customer.notes),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 20),
                      Text('Linked Invoices & Tab Charges (${rawInvoices.length})', style: AppTypography.cardHeading),
                      const SizedBox(height: 8),
                      if (rawInvoices.isEmpty)
                        Text('No invoices or tab charges logged for this customer yet.', style: AppTypography.metadata)
                      else
                        Table(
                          columnWidths: const {
                            0: FlexColumnWidth(1.5),
                            1: FlexColumnWidth(1.2),
                            2: FlexColumnWidth(1.2),
                            3: FlexColumnWidth(1.2),
                            4: FlexColumnWidth(1.1),
                          },
                          border: const TableBorder(
                            horizontalInside: BorderSide(color: AppColors.borderSubtle),
                          ),
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(color: AppColors.tableHeaderBackground),
                              children: [
                                Padding(padding: const EdgeInsets.all(8), child: Text('Ref #', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('Date', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('Total', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('Due', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('Status', style: AppTypography.tableHeader)),
                              ],
                            ),
                            ...rawInvoices.map((inv) => TableRow(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(inv.invoiceNumber, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(DateFormat('yyyy-MM-dd').format(inv.issueDate), style: AppTypography.metadata),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(CurrencyFormatter.formatBHD(inv.totalAmount, includeSymbol: false), textAlign: TextAlign.right),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(
                                        CurrencyFormatter.formatBHD(inv.balanceDue, includeSymbol: false),
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: inv.balanceDue > 0 ? AppColors.warning : AppColors.success,
                                        ),
                                      ),
                                    ),
                                    Padding(padding: const EdgeInsets.all(8), child: StatusBadge.fromStatus(inv.status)),
                                  ],
                                )),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openTabTransactionModal(CustomerModel customer, {required String initialAction}) {
    final store = ApexScope.of(context).apexStore;
    String action = initialAction;
    final amtCtrl = TextEditingController(
      text: initialAction == 'COLLECT_PAYMENT' && customer.receivablesBalance > 0
          ? customer.receivablesBalance.toStringAsFixed(3)
          : initialAction == 'SETTLE_PAYABLE' && customer.payablesBalance > 0
              ? customer.payablesBalance.toStringAsFixed(3)
              : '',
    );
    final descCtrl = TextEditingController();
    String paymentMethod = 'CASH';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final (title, glHint) = switch (action) {
            'COLLECT_PAYMENT' => (
                'Collect Tab / Receivable Payment',
                'DR Cash (1010) / Bank (1020), CR Accounts Receivable (1200)',
              ),
            'ADD_PAYABLE' => (
                'Record Customer Payable / Credit',
                'DR Other Expenses (6090), CR Accounts Payable (2010)',
              ),
            'SETTLE_PAYABLE' => (
                'Settle Payable to Customer',
                'DR Accounts Payable (2010), CR Cash (1010) / Bank (1020)',
              ),
            _ => (
                'Charge Customer Tab (Receivable)',
                'DR Accounts Receivable (1200), CR Sales Revenue (4010)',
              ),
          };

          return AlertDialog(
            title: Text('$title — ${customer.name}'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: action,
                    decoration: const InputDecoration(labelText: 'Action'),
                    items: const [
                      DropdownMenuItem(value: 'CHARGE', child: Text('Add Charge to Tab (Receivable +)')),
                      DropdownMenuItem(value: 'COLLECT_PAYMENT', child: Text('Collect Payment (Receivable -)')),
                      DropdownMenuItem(value: 'ADD_PAYABLE', child: Text('Record Payable Credit (Payable +)')),
                      DropdownMenuItem(value: 'SETTLE_PAYABLE', child: Text('Pay Out Payable (Payable -)')),
                    ],
                    onChanged: (v) {
                      if (v != null) setModalState(() => action = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amtCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Amount (BHD) *', suffixText: 'BHD'),
                  ),
                  if (action == 'COLLECT_PAYMENT' || action == 'SETTLE_PAYABLE') ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: paymentMethod,
                      decoration: const InputDecoration(labelText: 'Account'),
                      items: const [
                        DropdownMenuItem(value: 'CASH', child: Text('Cash on Hand (1010)')),
                        DropdownMenuItem(value: 'BANK', child: Text('Bank Account (1020)')),
                      ],
                      onChanged: (v) {
                        if (v != null) setModalState(() => paymentMethod = v);
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Note / Description',
                      hintText: 'e.g. Monthly coffee tab balance',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Ledger Impact: $glHint',
                      style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
                        if (amt <= 0) {
                          _showFeedback(false, 'Enter an amount greater than 0.');
                          return;
                        }
                        setModalState(() => isSubmitting = true);
                        final res = await store.recordCustomerTabTransaction(customer.id, {
                          'action': action,
                          'amount': amt,
                          'paymentMethod': paymentMethod,
                          if (descCtrl.text.trim().isNotEmpty) 'description': descCtrl.text.trim(),
                        });
                        if (!ctx.mounted) return;
                        if (res.success) {
                          Navigator.pop(ctx);
                          _showFeedback(true, res.message);
                        } else {
                          setModalState(() => isSubmitting = false);
                          _showFeedback(false, res.message);
                        }
                      },
                child: Text(isSubmitting ? 'Posting...' : 'Post & Update Ledger'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _detailRow(String label, String val) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: AppTypography.metadata),
        Text(val, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
      ],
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
    final filteredCustomers = store.customers.where((c) {
      if (_selectedCategoryFilter != 'ALL' && c.category != _selectedCategoryFilter) {
        return false;
      }
      if (!matchesDateRange(c.createdAt, _dateRange)) return false;
      final q = _searchQuery.toLowerCase();
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          c.crNumber.toLowerCase().contains(q) ||
          c.vatNumber.toLowerCase().contains(q) ||
          c.phone.toLowerCase().contains(q);
    }).toList();

    final tabCustomers = store.customers.where((c) {
      final isTabOrOpen =
          c.category == 'TAB' || c.receivablesBalance > 0 || c.payablesBalance > 0;
      if (!isTabOrOpen) return false;
      if (!matchesDateRange(c.createdAt, _dateRange)) return false;
      final q = _searchQuery.toLowerCase();
      return q.isEmpty || c.name.toLowerCase().contains(q) || c.phone.toLowerCase().contains(q);
    }).toList();

    final double totalReceivables = store.customers.fold(0.0, (sum, c) => sum + c.receivablesBalance);
    final double totalPayables = store.customers.fold(0.0, (sum, c) => sum + c.payablesBalance);

    final totalDir = filteredCustomers.length;
    final maxDirPage = math.max(1, (totalDir / _dirPageSize).ceil());
    final effectiveDirPage = _dirPage.clamp(1, maxDirPage);
    final dirStart = (effectiveDirPage - 1) * _dirPageSize;
    final pagedDirCustomers = totalDir == 0
        ? <CustomerModel>[]
        : filteredCustomers.skip(dirStart).take(_dirPageSize).toList();

    final totalTabs = tabCustomers.length;
    final maxTabsPage = math.max(1, (totalTabs / _tabsPageSize).ceil());
    final effectiveTabsPage = _tabsPage.clamp(1, maxTabsPage);
    final tabsStart = (effectiveTabsPage - 1) * _tabsPageSize;
    final pagedTabCustomers = totalTabs == 0
        ? <CustomerModel>[]
        : tabCustomers.skip(tabsStart).take(_tabsPageSize).toList();

    return Padding(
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
                  Text('Customers, Corporates & Tabs', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text(
                    'Click any customer to inspect full Receivables, Payables, and Tab ledger history.',
                    style: AppTypography.bodySecondary,
                  ),
                ],
              ),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _openAddCustomerModal(defaultCategory: 'TAB'),
                    icon: const Icon(Icons.tab_outlined, size: 17),
                    label: const Text('New Tab Customer'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: () => _openAddCustomerModal(),
                    icon: const Icon(Icons.person_add_outlined, size: 18),
                    label: const Text('New Customer'),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 18),

          Row(
            children: [
              _buildSummaryCard('Total Customers', '${store.customers.length}', Icons.groups_outlined),
              const SizedBox(width: 14),
              _buildSummaryCard(
                'Total Receivables (To Receive)',
                CurrencyFormatter.formatBHD(totalReceivables),
                Icons.call_received_outlined,
                color: AppColors.warning,
              ),
              const SizedBox(width: 14),
              _buildSummaryCard(
                'Total Payables (To Pay)',
                CurrencyFormatter.formatBHD(totalPayables),
                Icons.call_made_outlined,
                color: AppColors.danger,
              ),
              const SizedBox(width: 14),
              _buildSummaryCard(
                'Tab Customers',
                '${store.customers.where((c) => c.category == 'TAB').length}',
                Icons.receipt_long_outlined,
                color: AppColors.primaryAccent,
              ),
            ],
          ),

          const SizedBox(height: 16),

          Container(
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
            ),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: AppColors.primaryAccent,
              unselectedLabelColor: AppColors.secondaryText,
              indicatorColor: AppColors.primaryAccent,
              tabs: [
                Tab(text: 'Customer Directory (${filteredCustomers.length})'),
                Tab(text: 'Customer Tabs (${tabCustomers.length})'),
              ],
            ),
          ),

          const SizedBox(height: 14),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // SUB-TAB 1: DIRECTORY
                Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final cat in const [
                              ('ALL', 'All Categories'),
                              ('CUSTOMER', 'Customers'),
                              ('CORPORATE', 'Corporates'),
                              ('TAB', 'Tabs'),
                            ])
                              ChoiceChip(
                                label: Text(
                                  cat.$2,
                                  style: TextStyle(
                                    color: _selectedCategoryFilter == cat.$1 ? Colors.white : AppColors.primaryText,
                                    fontWeight: _selectedCategoryFilter == cat.$1 ? FontWeight.w600 : FontWeight.normal,
                                  ),
                                ),
                                selected: _selectedCategoryFilter == cat.$1,
                                selectedColor: AppColors.primaryAccent,
                                backgroundColor: AppColors.surface,
                                onSelected: (_) => setState(() { _selectedCategoryFilter = cat.$1; _dirPage = 1; }),
                              ),
                          ],
                        ),
                        Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 280,
                              child: TextField(
                                onChanged: (val) => setState(() { _searchQuery = val; _dirPage = 1; _tabsPage = 1; }),
                                decoration: const InputDecoration(
                                  hintText: 'Search name, CR, VAT, or phone...',
                                  prefixIcon: Icon(Icons.search, size: 18, color: AppColors.secondaryText),
                                  isDense: true,
                                ),
                              ),
                            ),
                            DateRangeFilterButton(
                              selectedRange: _dateRange,
                              onChanged: (range) => setState(() {
                                _dateRange = range;
                                _dirPage = 1;
                                _tabsPage = 1;
                              }),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: AppCard(
                        padding: EdgeInsets.zero,
                        child: LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: math.max(920.0, constraints.maxWidth),
                              ),
                              child: SingleChildScrollView(
                                child: Table(
                            columnWidths: const {
                              0: FlexColumnWidth(2.6),
                              1: FlexColumnWidth(1.9),
                              2: FlexColumnWidth(1.9),
                              3: FlexColumnWidth(1.5),
                              4: FlexColumnWidth(1.4),
                              5: FlexColumnWidth(1.0),
                              6: FlexColumnWidth(1.3),
                            },
                            children: [
                              TableRow(
                                decoration: const BoxDecoration(
                                  color: AppColors.surfaceSubtle,
                                  border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                                ),
                                children: [
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Customer / Category', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Tax & Reg (CR / VAT)', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Contact', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Receivables', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Payables', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Status', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                ],
                              ),
                              ...pagedDirCustomers.map((c) {
                                return TableRow(
                                  decoration: const BoxDecoration(
                                    border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                                  ),
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: InkWell(
                                        onTap: () => _openCustomerDetailsPopup(c),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    c.name,
                                                    style: AppTypography.bodyMedium.copyWith(
                                                      fontWeight: FontWeight.w600,
                                                      color: AppColors.primaryAccent,
                                                      decoration: TextDecoration.underline,
                                                    ),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                _categoryPill(c.category),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('CR: ${c.crNumber.isEmpty ? "—" : c.crNumber}', style: AppTypography.metadata.copyWith(fontFamily: 'monospace')),
                                          Text('VAT: ${c.vatNumber.isEmpty ? "—" : c.vatNumber}', style: AppTypography.metadata.copyWith(fontFamily: 'monospace', color: AppColors.primaryAccent)),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(c.phone.isEmpty ? '—' : c.phone, style: AppTypography.bodySecondary),
                                          Text(c.email.isEmpty ? '—' : c.email, style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(
                                        CurrencyFormatter.formatBHD(c.receivablesBalance),
                                        textAlign: TextAlign.right,
                                        style: AppTypography.financialTableAmount.copyWith(
                                          color: c.receivablesBalance > 0 ? AppColors.warning : AppColors.primaryText,
                                          fontWeight: c.receivablesBalance > 0 ? FontWeight.w700 : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(
                                        CurrencyFormatter.formatBHD(c.payablesBalance),
                                        textAlign: TextAlign.right,
                                        style: AppTypography.financialTableAmount.copyWith(
                                          color: c.payablesBalance > 0 ? AppColors.danger : AppColors.secondaryText,
                                          fontWeight: c.payablesBalance > 0 ? FontWeight.w700 : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: StatusBadge.fromStatus(c.status),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 2,
                                        runSpacing: 2,
                                        children: [
                                          IconButton(
                                            icon: const Icon(Icons.visibility_outlined, size: 16, color: AppColors.primaryAccent),
                                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                            padding: EdgeInsets.zero,
                                            tooltip: 'View Details & Ledger',
                                            onPressed: () => _openCustomerDetailsPopup(c),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.secondaryText),
                                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                            padding: EdgeInsets.zero,
                                            tooltip: 'Edit Customer',
                                            onPressed: () => _openEditCustomerModal(c),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                            padding: EdgeInsets.zero,
                                            tooltip: 'Archive Customer',
                                            onPressed: () => _confirmArchiveCustomer(c),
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
                      ),
                    ),
                  ),
                ),
              ),
                AppTablePagination(
                  currentPage: effectiveDirPage,
                  totalRecords: totalDir,
                  pageSize: _dirPageSize,
                  onPageChanged: (p) => setState(() => _dirPage = p),
                  onPageSizeChanged: (s) => setState(() {
                    _dirPageSize = s;
                    _dirPage = 1;
                  }),
                ),
              ],
            ),

                // SUB-TAB 2: CUSTOMER TABS
                AppCard(
                  padding: EdgeInsets.zero,
                  expandChild: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Customers assigned to the "Tabs" category or carrying open credit tab / payable balances.',
                                style: AppTypography.metadata,
                              ),
                            ),
                            const SizedBox(width: 12),
                            OutlinedButton.icon(
                              onPressed: () => _openAddCustomerModal(defaultCategory: 'TAB'),
                              icon: const Icon(Icons.add, size: 16),
                              label: const Text('Add Tab Account'),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.borderSubtle),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: math.max(920.0, constraints.maxWidth),
                              ),
                              child: SingleChildScrollView(
                                child: Table(
                            columnWidths: const {
                              0: FlexColumnWidth(2.4),
                              1: FlexColumnWidth(1.5),
                              2: FlexColumnWidth(1.4),
                              3: FlexColumnWidth(1.4),
                              4: FlexColumnWidth(2.8),
                            },
                            children: [
                              TableRow(
                                decoration: const BoxDecoration(color: AppColors.surfaceSubtle),
                                children: [
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Tab Account', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Phone', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Tab Receivable', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Payable Credit', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(12), child: Text('Tab Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                ],
                              ),
                              ...pagedTabCustomers.map((c) => TableRow(
                                    decoration: const BoxDecoration(
                                      border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                                    ),
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: InkWell(
                                          onTap: () => _openCustomerDetailsPopup(c),
                                          child: Row(
                                            children: [
                                              Text(
                                                c.name,
                                                style: AppTypography.bodyMedium.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: AppColors.primaryAccent,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              _categoryPill(c.category),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(c.phone.isEmpty ? '—' : c.phone, style: AppTypography.metadata),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(
                                          CurrencyFormatter.formatBHD(c.receivablesBalance),
                                          textAlign: TextAlign.right,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: c.receivablesBalance > 0 ? AppColors.warning : AppColors.success,
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(
                                          CurrencyFormatter.formatBHD(c.payablesBalance),
                                          textAlign: TextAlign.right,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: c.payablesBalance > 0 ? AppColors.danger : AppColors.secondaryText,
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                        child: Wrap(
                                          alignment: WrapAlignment.center,
                                          spacing: 6,
                                          children: [
                                            OutlinedButton(
                                              onPressed: () => _openTabTransactionModal(c, initialAction: 'CHARGE'),
                                              child: const Text('Charge Tab'),
                                            ),
                                            ElevatedButton(
                                              onPressed: () => _openTabTransactionModal(c, initialAction: 'COLLECT_PAYMENT'),
                                              child: const Text('Collect'),
                                            ),
                                            IconButton(
                                              tooltip: 'Detailed Popup',
                                              icon: const Icon(Icons.visibility_outlined, size: 17),
                                              onPressed: () => _openCustomerDetailsPopup(c),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  )),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AppTablePagination(
                  currentPage: effectiveTabsPage,
                  totalRecords: totalTabs,
                  pageSize: _tabsPageSize,
                  onPageChanged: (p) => setState(() => _tabsPage = p),
                  onPageSizeChanged: (s) => setState(() {
                    _tabsPageSize = s;
                    _tabsPage = 1;
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  ],
),
);
  }

  Widget _buildSummaryCard(String title, String value, IconData icon, {Color? color}) {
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
                  Text(
                    value,
                    style: AppTypography.sectionHeading.copyWith(
                      color: color ?? AppColors.primaryText,
                      fontSize: 16,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(icon, size: 20, color: color ?? AppColors.secondaryText),
          ],
        ),
      ),
    );
  }
}
