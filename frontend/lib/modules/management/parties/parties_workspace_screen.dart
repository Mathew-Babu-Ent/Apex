import 'package:flutter/material.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_table_pagination.dart';
import '../../../core/widgets/stat_card.dart';
import '../../../core/widgets/status_badge.dart';
import 'aging_report_tab.dart';
import 'party_detail_dialog.dart';
import 'party_form_dialog.dart';

enum PartyWorkspaceMode { receivables, payables }

/// Shared workspace widget powering both the **Receivables** (Customer AR 1200)
/// and **Payables** (Supplier AP 2010) pages without duplicating table/aging code.
class PartiesWorkspaceScreen extends StatefulWidget {
  final PartyWorkspaceMode mode;
  final Function(String) onNavigate;

  const PartiesWorkspaceScreen({
    super.key,
    required this.mode,
    required this.onNavigate,
  });

  @override
  State<PartiesWorkspaceScreen> createState() => _PartiesWorkspaceScreenState();
}

class _PartiesWorkspaceScreenState extends State<PartiesWorkspaceScreen> {
  int _activeTab = 0; // 0 = Directory, 1 = Aging Report
  String _searchQuery = '';
  String _filterChip = 'All';
  int _pageNumber = 1;
  final int _pageSize = 20;

  bool get _isReceivables => widget.mode == PartyWorkspaceMode.receivables;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final store = ApexScope.of(context).apexStore;
      if (store.parties.isEmpty) {
        store.loadParties(role: 'ALL', includeInactive: true);
      }
    });
  }

  List<PartyModel> _filteredParties(List<PartyModel> all) {
    final roleFiltered = all.where((p) => _isReceivables ? p.isCustomer : p.isSupplier).toList();
    return roleFiltered.where((p) {
      if (_filterChip == 'Open Balance') {
        final bal = _isReceivables ? p.receivableBalance : p.payableBalance;
        if (bal <= 0) return false;
      } else if (_filterChip == 'Overdue') {
        final ov = _isReceivables ? p.overdueReceivableAmount : p.overduePayableAmount;
        if (ov <= 0) return false;
      } else if (_filterChip == 'Dual Role') {
        if (!(p.isCustomer && p.isSupplier)) return false;
      } else if (_filterChip == 'Tab Enabled' && _isReceivables) {
        if (p.customerProfile?.allowTab != true) return false;
      }

      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        return p.name.toLowerCase().contains(q) ||
            (p.phone ?? '').toLowerCase().contains(q) ||
            (p.email ?? '').toLowerCase().contains(q) ||
            (p.crNumber ?? '').toLowerCase().contains(q) ||
            (p.vatNumber ?? '').toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final auth = scope.authService;
    final canCreate = _isReceivables
        ? auth.hasAnyPermission(['sales.create', 'invoicing.create'])
        : auth.hasAnyPermission(['purchases.create', 'inventory.suppliers']);

    final allRoleParties = store.parties.where((p) => _isReceivables ? p.isCustomer : p.isSupplier).toList();
    final filtered = _filteredParties(store.parties);

    final totalBalance = allRoleParties.fold<double>(
      0.0,
      (sum, p) => sum + (_isReceivables ? p.receivableBalance : p.payableBalance),
    );
    final totalOverdue = allRoleParties.fold<double>(
      0.0,
      (sum, p) => sum + (_isReceivables ? p.overdueReceivableAmount : p.overduePayableAmount),
    );
    final dualRoleCount = allRoleParties.where((p) => p.isCustomer && p.isSupplier).length;
    final pageCount = (filtered.length / _pageSize).ceil().clamp(1, 999);
    final safePage = _pageNumber.clamp(1, pageCount);
    final pageRows = filtered.skip((safePage - 1) * _pageSize).take(_pageSize).toList();

    final filterChips = _isReceivables
        ? const ['All', 'Open Balance', 'Overdue', 'Tab Enabled', 'Dual Role']
        : const ['All', 'Open Balance', 'Overdue', 'Dual Role'];

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_isReceivables ? 'Receivables' : 'Payables', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text(
                    _isReceivables
                        ? 'Customer Parties, AR 1200 Sub-Ledgers, Statements of Account & Receivables Aging.'
                        : 'Supplier Parties, AP 2010 Sub-Ledgers, Vendor Statements & Payables Aging.',
                    style: AppTypography.bodySecondary,
                  ),
                ],
              ),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => store.loadParties(role: 'ALL', includeInactive: true),
                    icon: const Icon(Icons.refresh, size: 17),
                    label: const Text('Refresh'),
                  ),
                  const SizedBox(width: 10),
                  if (canCreate)
                    ElevatedButton.icon(
                      onPressed: () => PartyFormDialog.show(
                        context,
                        defaultIsCustomer: _isReceivables,
                        defaultIsSupplier: !_isReceivables,
                      ),
                      icon: const Icon(Icons.person_add_alt_1, size: 17),
                      label: Text(_isReceivables ? 'Add Customer' : 'Add Supplier'),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Sub-Tabs: Directory vs Aging Report
          Row(
            children: [
              _TabPill(
                label: _isReceivables ? 'Customer Parties (${allRoleParties.length})' : 'Supplier Parties (${allRoleParties.length})',
                icon: Icons.people_outline,
                selected: _activeTab == 0,
                onTap: () => setState(() => _activeTab = 0),
              ),
              const SizedBox(width: 10),
              _TabPill(
                label: _isReceivables ? 'Receivables Aging' : 'Payables Aging',
                icon: Icons.schedule_outlined,
                selected: _activeTab == 1,
                onTap: () => setState(() => _activeTab = 1),
              ),
            ],
          ),
          const SizedBox(height: 20),

          if (_activeTab == 1)
            AgingReportTab(isReceivables: _isReceivables)
          else ...[
            // KPI Row
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: 240,
                  child: StatCard(
                    title: _isReceivables ? 'Total Receivables (AR 1200)' : 'Total Payables (AP 2010)',
                    amount: totalBalance,
                    icon: _isReceivables ? Icons.account_balance_wallet_outlined : Icons.request_quote_outlined,
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: StatCard(
                    title: _isReceivables ? 'Overdue Receivables' : 'Overdue Payables',
                    amount: totalOverdue,
                    icon: Icons.warning_amber_rounded,
                    isNegativeAlert: totalOverdue > 0,
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                _isReceivables ? 'Active Customers' : 'Active Suppliers',
                                style: AppTypography.metadata,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.apartment_outlined, size: 18, color: AppColors.success),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text('${allRoleParties.length}', style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Dual-Role Parties',
                                style: AppTypography.metadata,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.swap_horiz, size: 18, color: AppColors.primaryAccent),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text('$dualRoleCount', style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Search + Filters
            AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Wrap(
                spacing: 14,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 320,
                    child: TextField(
                      onChanged: (val) => setState(() {
                        _searchQuery = val;
                        _pageNumber = 1;
                      }),
                      decoration: const InputDecoration(
                        hintText: 'Search party name, phone, email, CR, or VAT...',
                        prefixIcon: Icon(Icons.search, size: 19, color: AppColors.secondaryText),
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: filterChips.map((chip) {
                      final selected = _filterChip == chip;
                      return ChoiceChip(
                        label: Text(chip),
                        selected: selected,
                        onSelected: (_) => setState(() {
                          _filterChip = chip;
                          _pageNumber = 1;
                        }),
                        selectedColor: AppColors.primaryAccentLight,
                        labelStyle: AppTypography.buttonText.copyWith(
                          color: selected ? AppColors.primaryAccent : AppColors.secondaryText,
                          fontSize: 12,
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Parties Table
            AppCard(
              padding: EdgeInsets.zero,
              child: store.isLoadingParties && allRoleParties.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : pageRows.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 48),
                          child: Center(
                            child: Text(
                              _isReceivables
                                  ? 'No customer parties match the current filter.'
                                  : 'No supplier parties match the current filter.',
                              style: AppTypography.bodySecondary,
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 1060),
                                child: Table(
                                  columnWidths: const {
                                    0: FlexColumnWidth(2.6),
                                    1: FlexColumnWidth(1.5),
                                    2: FlexColumnWidth(1.4),
                                    3: FlexColumnWidth(1.2),
                                    4: FlexColumnWidth(1.4),
                                    5: FlexColumnWidth(1.3),
                                    6: FlexColumnWidth(1.3),
                                  },
                                  children: [
                                    TableRow(
                                      decoration: const BoxDecoration(
                                        color: AppColors.tableHeaderBackground,
                                        border: Border(bottom: BorderSide(color: AppColors.border)),
                                      ),
                                      children: [
                                        Padding(padding: const EdgeInsets.all(12), child: Text('PARTY IDENTITY', style: AppTypography.tableHeader)),
                                        Padding(padding: const EdgeInsets.all(12), child: Text('CONTACT', style: AppTypography.tableHeader)),
                                        Padding(padding: const EdgeInsets.all(12), child: Text('SUB-LEDGER & TERMS', style: AppTypography.tableHeader)),
                                        Padding(padding: const EdgeInsets.all(12), child: Text('OPEN DOCS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text(
                                            _isReceivables ? 'RECEIVABLE (BHD)' : 'PAYABLE (BHD)',
                                            textAlign: TextAlign.right,
                                            style: AppTypography.tableHeader,
                                          ),
                                        ),
                                        Padding(padding: const EdgeInsets.all(12), child: Text('OVERDUE (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                        Padding(padding: const EdgeInsets.all(12), child: Text('ACTIONS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                      ],
                                    ),
                                    ...pageRows.map((p) {
                                      final bal = _isReceivables ? p.receivableBalance : p.payableBalance;
                                      final ov = _isReceivables ? p.overdueReceivableAmount : p.overduePayableAmount;
                                      final openCount = _isReceivables ? p.openInvoiceCount : p.openBillCount;
                                      final ledgerCode = _isReceivables
                                          ? (p.customerLedger?.code ?? 'AR')
                                          : (p.supplierLedger?.code ?? 'AP');
                                      final terms = _isReceivables
                                          ? (p.customerProfile?.paymentTerms ?? 'Net 30')
                                          : (p.supplierProfile?.paymentTerms ?? 'Net 30');

                                      return TableRow(
                                        decoration: const BoxDecoration(
                                          border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                                        ),
                                        children: [
                                          InkWell(
                                            onTap: () => PartyDetailDialog.show(
                                              context,
                                              party: p,
                                              initialLedgerType: _isReceivables ? 'CUSTOMER' : 'SUPPLIER',
                                            ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(12),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Icon(
                                                        p.partyType == 'COMPANY' ? Icons.business : Icons.person_outline,
                                                        size: 16,
                                                        color: AppColors.primaryAccent,
                                                      ),
                                                      const SizedBox(width: 8),
                                                      Flexible(
                                                        child: Text(
                                                          p.name,
                                                          style: AppTypography.bodyMedium.copyWith(
                                                            fontWeight: FontWeight.w600,
                                                            color: AppColors.primaryAccent,
                                                          ),
                                                          overflow: TextOverflow.ellipsis,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Wrap(
                                                    spacing: 4,
                                                    children: [
                                                      StatusBadge(
                                                        label: p.partyType == 'COMPANY' ? 'Company' : 'Individual',
                                                        variant: BadgeVariant.neutral,
                                                      ),
                                                      if (p.isCustomer && p.isSupplier)
                                                        const StatusBadge(label: 'Dual: Customer + Supplier', variant: BadgeVariant.information),
                                                      if (_isReceivables && p.customerProfile?.allowTab == true)
                                                        const StatusBadge(label: 'Tab', variant: BadgeVariant.warning),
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
                                                Text((p.phone ?? '').isNotEmpty ? p.phone! : '-', style: AppTypography.bodyMedium.copyWith(fontSize: 12)),
                                                Text((p.email ?? '').isNotEmpty ? p.email! : (p.crNumber ?? ''), style: AppTypography.metadata.copyWith(fontSize: 11)),
                                              ],
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(ledgerCode, style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600)),
                                                Text(terms, style: AppTypography.metadata.copyWith(fontSize: 11)),
                                              ],
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Center(
                                              child: StatusBadge(
                                                label: '$openCount',
                                                variant: openCount > 0 ? BadgeVariant.information : BadgeVariant.neutral,
                                              ),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Text(
                                              CurrencyFormatter.formatBHD(bal, includeSymbol: false),
                                              textAlign: TextAlign.right,
                                              style: AppTypography.financialTableAmount.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: bal > 0 ? AppColors.primaryText : AppColors.secondaryText,
                                              ),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Text(
                                              ov > 0 ? CurrencyFormatter.formatBHD(ov, includeSymbol: false) : '-',
                                              textAlign: TextAlign.right,
                                              style: AppTypography.financialTableAmount.copyWith(
                                                color: ov > 0 ? AppColors.danger : AppColors.mutedText,
                                                fontWeight: ov > 0 ? FontWeight.w700 : FontWeight.normal,
                                              ),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.all(8),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                IconButton(
                                                  tooltip: 'Statement & Sub-Ledger',
                                                  icon: const Icon(Icons.menu_book_outlined, size: 17, color: AppColors.primaryAccent),
                                                  onPressed: () => PartyDetailDialog.show(
                                                    context,
                                                    party: p,
                                                    initialLedgerType: _isReceivables ? 'CUSTOMER' : 'SUPPLIER',
                                                  ),
                                                ),
                                                if (canCreate)
                                                  IconButton(
                                                    tooltip: 'Edit Party',
                                                    icon: const Icon(Icons.edit_outlined, size: 17, color: AppColors.secondaryText),
                                                    onPressed: () => PartyFormDialog.show(context, existingParty: p),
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
                            if (filtered.length > _pageSize)
                              AppTablePagination(
                                totalRecords: filtered.length,
                                currentPage: safePage,
                                pageSize: _pageSize,
                                onPageChanged: (next) => setState(() => _pageNumber = next),
                              ),
                          ],
                        ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _TabPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.primaryAccentLight : AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? AppColors.primaryAccent : AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: selected ? AppColors.primaryAccent : AppColors.secondaryText),
            const SizedBox(width: 8),
            Text(
              label,
              style: AppTypography.buttonText.copyWith(
                color: selected ? AppColors.primaryAccent : AppColors.secondaryText,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
