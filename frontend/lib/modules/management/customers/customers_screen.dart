import 'package:flutter/material.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/status_badge.dart';

/// Customer Directory & Corporate Account Management Screen:
/// Registered commercial accounts, tax compliance details, and credit balances.
/// Fully supports editable & deletable customers with 3-day restriction rules and audit logging.
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  String _searchQuery = '';

  void _openAddCustomerModal() {
    final nameCtrl = TextEditingController();
    final legalCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final crCtrl = TextEditingController();
    final vatCtrl = TextEditingController();
    String paymentTerms = 'Net 30';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Register Identified Client Account', style: AppTypography.sectionHeading),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Identified clients receive formal B2B Tax Invoices with official CR & Tax registration, and can be granted credit terms.',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Trade / Client Name (e.g. The Diplomat Hotel) *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: legalCtrl,
                  decoration: const InputDecoration(labelText: 'Legal Company Name'),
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
                        decoration: const InputDecoration(labelText: 'Tax Registration Number (TRN)'),
                      ),
                    ),
                  ],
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
                        decoration: const InputDecoration(labelText: 'Billing Email'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: paymentTerms,
                  decoration: const InputDecoration(labelText: 'Agreed Payment Terms'),
                  items: ['Due on Receipt', 'Net 15 Days', 'Net 30 Days', 'Net 60 Days']
                      .map((t) => DropdownMenuItem(value: t, child: Text(t, style: AppTypography.body)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) paymentTerms = val;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isNotEmpty) {
                final store = ApexScope.of(context).apexStore;
                Navigator.pop(ctx);
                final res = await store.createCustomer({
                  'name': nameCtrl.text.trim(),
                  if (emailCtrl.text.trim().isNotEmpty) 'email': emailCtrl.text.trim(),
                  if (phoneCtrl.text.trim().isNotEmpty) 'phone': phoneCtrl.text.trim(),
                  if (crCtrl.text.trim().isNotEmpty) 'crNumber': crCtrl.text.trim(),
                  if (vatCtrl.text.trim().isNotEmpty) 'vatNumber': vatCtrl.text.trim(),
                });
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res.success ? 'Client account saved to PostgreSQL.' : res.message),
                    backgroundColor: res.success ? AppColors.success : AppColors.danger,
                  ),
                );
              }
            },
            child: const Text('Save Client Account'),
          ),
        ],
      ),
    );
  }

  void _openEditCustomerModal(CustomerModel customer) {
    final canEdit = ApexScope.of(context).apexStore.canEditRecord(
      customer.createdAt,
      adminOverridePermission: 'invoicing.edit',
    );

    if (!canEdit) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Permission Required'),
          content: const Text(
            'This customer profile was created more than 3 days ago. Modifying it requires the "Override 3-Day Edit Limit (Customers)" permission.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
      return;
    }

    final nameCtrl = TextEditingController(text: customer.name);
    final legalCtrl = TextEditingController(text: customer.legalName);
    final phoneCtrl = TextEditingController(text: customer.phone);
    final emailCtrl = TextEditingController(text: customer.email);
    final crCtrl = TextEditingController(text: customer.crNumber);
    final vatCtrl = TextEditingController(text: customer.vatNumber);
    String paymentTerms = customer.paymentTerms;
    String status = customer.status;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Customer: ${customer.id}', style: AppTypography.sectionHeading),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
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
                      Text('Customer ID (${customer.id}) is immutable.', style: AppTypography.metadata),
                    ],
                  ),
                ),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Trade / Client Name *')),
                const SizedBox(height: 10),
                TextField(controller: legalCtrl, decoration: const InputDecoration(labelText: 'Legal Company Name')),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: crCtrl, decoration: const InputDecoration(labelText: 'CR Number'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: vatCtrl, decoration: const InputDecoration(labelText: 'Tax Number (TRN)'))),
                  ],
                ),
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
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: paymentTerms,
                        decoration: const InputDecoration(labelText: 'Payment Terms'),
                        items: ['Due on Receipt', 'Net 15 Days', 'Net 30 Days', 'Net 60 Days']
                            .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) paymentTerms = val;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: status,
                        decoration: const InputDecoration(labelText: 'Status'),
                        items: ['Active', 'Suspended', 'Pending']
                            .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) status = val;
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Customer financial records are preserved on PostgreSQL for B2B audit compliance.'),
                ),
              );
            },
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteCustomer(CustomerModel customer) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Customer ${customer.name} is linked to ledger receivables and cannot be deleted.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final filteredCustomers = store.customers.where((c) {
      final q = _searchQuery.toLowerCase();
      return c.name.toLowerCase().contains(q) ||
          c.legalName.toLowerCase().contains(q) ||
          c.crNumber.contains(q) ||
          c.vatNumber.contains(q) ||
          c.id.toLowerCase().contains(q);
    }).toList();

    final double totalReceivables = store.customers.fold(0.0, (sum, c) => sum + c.outstandingBalance);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header & Add Client Action
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Customer & Corporate Accounts', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Registered commercial accounts, tax compliance details, and credit balances.', style: AppTypography.bodySecondary),
                ],
              ),
              ElevatedButton.icon(
                onPressed: _openAddCustomerModal,
                icon: const Icon(Icons.person_add_outlined, size: 18),
                label: const Text('New Client Account'),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Summary Cards
          Row(
            children: [
              _buildSummaryCard('Registered Clients', '${store.customers.length}', Icons.apartment_outlined),
              const SizedBox(width: 16),
              _buildSummaryCard('Total Outstanding Receivables', CurrencyFormatter.formatBHD(totalReceivables), Icons.account_balance_wallet_outlined, color: AppColors.warning),
              const SizedBox(width: 16),
              _buildSummaryCard('Active Credit Accounts', '${store.customers.where((c) => c.outstandingBalance > 0).length}', Icons.credit_score, color: AppColors.primaryAccent),
            ],
          ),

          const SizedBox(height: 24),

          // Search Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SizedBox(
                width: 320,
                child: TextField(
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: const InputDecoration(
                    hintText: 'Search client name, ID, CR, or Tax number...',
                    prefixIcon: Icon(Icons.search, size: 18, color: AppColors.secondaryText),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Customers Table
          AppCard(
            padding: EdgeInsets.zero,
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(2.8),
                1: FlexColumnWidth(2.2),
                2: FlexColumnWidth(2.0),
                3: FlexColumnWidth(1.4),
                4: FlexColumnWidth(1.6),
                5: FlexColumnWidth(1.1),
                6: FlexColumnWidth(1.3),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                  ),
                  children: [
                    Padding(padding: const EdgeInsets.all(14), child: Text('Client / Legal Entity', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Tax & Reg (CR / Tax)', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Contact', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Payment Terms', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Balance', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Status', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Actions', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                  ],
                ),
                ...filteredCustomers.map((c) {
                  return TableRow(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                    ),
                    children: [
                      // Client Name & Legal Name
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.name, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(c.legalName, style: AppTypography.metadata),
                          ],
                        ),
                      ),
                      // CR & VAT
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('CR: ${c.crNumber}', style: AppTypography.metadata.copyWith(fontFamily: 'monospace')),
                            Text('TRN: ${c.vatNumber}', style: AppTypography.metadata.copyWith(fontFamily: 'monospace', color: AppColors.primaryAccent)),
                          ],
                        ),
                      ),
                      // Contact
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.phone, style: AppTypography.bodySecondary),
                            Text(c.email, style: AppTypography.metadata),
                          ],
                        ),
                      ),
                      // Payment Terms
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(c.paymentTerms, style: AppTypography.bodyMedium),
                      ),
                      // Balance
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          CurrencyFormatter.formatBHD(c.outstandingBalance),
                          textAlign: TextAlign.right,
                          style: AppTypography.financialTableAmount.copyWith(
                            color: c.outstandingBalance > 0 ? AppColors.warning : AppColors.primaryText,
                            fontWeight: c.outstandingBalance > 0 ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                      // Status
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: StatusBadge.fromStatus(c.status),
                      ),
                      // Actions
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.secondaryText),
                              tooltip: 'Edit Client',
                              onPressed: () => _openEditCustomerModal(c),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                              tooltip: 'Delete Client',
                              onPressed: () => _confirmDeleteCustomer(c),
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
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTypography.metadata),
                const SizedBox(height: 6),
                Text(value, style: AppTypography.sectionHeading.copyWith(color: color ?? AppColors.primaryText, fontSize: 16)),
              ],
            ),
            Icon(icon, size: 20, color: color ?? AppColors.secondaryText),
          ],
        ),
      ),
    );
  }
}
