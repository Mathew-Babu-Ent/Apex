import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/status_badge.dart';
import '../../core/sync/data_refresh_notifier.dart';
import '../../widgets/edit_journal_entry_modal.dart';
import '../../widgets/journal_entry_detail_modal.dart';
import '../management/parties/party_detail_dialog.dart';

/// Accounts & Ledgers Screen:
/// - Compact view of all accounts/ledgers with short code badge (e.g. ACC-1010) and live balance.
/// - Create new ledger accounts (with optional atomic opening balance journal).
/// - Real Edit & Delete actions wired to PostgreSQL `/api/v1/accounting/accounts/:id`.
/// - Dedicated T-Account ledger subpage with exact Journal Entry drilldown.
class AccountsLedgerScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const AccountsLedgerScreen({super.key, this.onNavigate});

  @override
  State<AccountsLedgerScreen> createState() => _AccountsLedgerScreenState();
}

class _AccountsLedgerScreenState extends State<AccountsLedgerScreen> {
  AccountModel? _selectedAccount;
  String _searchQuery = '';
  DateTimeRange? _overviewDateRange;
  String _selectedCategoryTab = 'All';
  String _txSourceFilter = 'All';
  String _ledgerDateFilter = 'ALL';
  DateTimeRange? _ledgerDateRange;
  String _ledgerSearchQuery = '';
  bool _refreshing = false;
  bool _partiesRequested = false;

  @override
  void initState() {
    super.initState();
    dataRefreshNotifier.addListener(_onDomainRefreshed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _partiesRequested) return;
      final store = ApexScope.of(context).apexStore;
      if (store.parties.isEmpty && !store.isLoadingParties) {
        _partiesRequested = true;
        store.loadParties();
      }
    });
  }

  @override
  void dispose() {
    dataRefreshNotifier.removeListener(_onDomainRefreshed);
    super.dispose();
  }

  void _onDomainRefreshed() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final store = ApexScope.of(context).apexStore;
    await Future.wait([
      store.loadAccounting(),
      store.loadParties(),
    ]);
    if (mounted) setState(() => _refreshing = false);
  }

  String _toBackendCategory(String cat) {
    final lower = cat.toLowerCase();
    if (lower.startsWith('asset')) return 'ASSET';
    if (lower.startsWith('liab')) return 'LIABILITY';
    if (lower.startsWith('equ')) return 'EQUITY';
    if (lower.startsWith('rev')) return 'REVENUE';
    return 'EXPENSE';
  }

  String _normalizeCategoryLabel(String cat) {
    final lower = cat.toLowerCase();
    if (lower.startsWith('asset')) return 'Asset';
    if (lower.startsWith('liab')) return 'Liability';
    if (lower.startsWith('equ')) return 'Equity';
    if (lower.startsWith('rev')) return 'Revenue';
    return 'Expense';
  }

  void _openCreateAccountDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreateAccountModal(
        suggestedCode: '${1050 + store.chartOfAccounts.length * 10}',
        onCreated: (newAccount, openingBalance) async {
          final res = await store.createAccount({
            'code': newAccount.code,
            'name': newAccount.name,
            'category': _toBackendCategory(newAccount.category),
            'normalBalance': newAccount.normalBalance.toUpperCase(),
            if (openingBalance > 0) 'openingBalance': openingBalance,
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success
                  ? 'Ledger account "${newAccount.code} - ${newAccount.name}" created.'
                  : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  void _openEditAccountDialog(AccountModel acc) {
    final store = ApexScope.of(context).apexStore;
    if (!ApexScope.of(context).authService.hasPermission('accounting.accounts.manage')) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Permission Required'),
          content: const Text('Modifying ledger accounts requires the "accounting.accounts.manage" permission.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _EditAccountModal(
        account: acc,
        normalizedCategory: _normalizeCategoryLabel(acc.category),
        onSaved: (name, category, normalBalance, isActive) async {
          final res = await store.updateAccount(acc.id, {
            'name': name,
            'category': _toBackendCategory(category),
            'normalBalance': normalBalance.toUpperCase(),
            'isActive': isActive,
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Updated ledger account ${acc.code}.' : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  void _confirmDeleteAccount(AccountModel acc) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Ledger ${acc.code}?'),
        content: Text(
          acc.isSystem
              ? 'Account ${acc.code} (${acc.name}) is a system control account and cannot be deleted.'
              : 'Delete "${acc.code} - ${acc.name}"? Only custom accounts with zero posted ledger lines can be deleted.',
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (!acc.isSystem)
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await store.deleteAccount(acc.id);
                if (!mounted) return;
                if (res.success && _selectedAccount?.id == acc.id) {
                  setState(() => _selectedAccount = null);
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res.success ? 'Account ${acc.code} deleted.' : res.message),
                    backgroundColor: res.success ? AppColors.success : AppColors.danger,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
              child: const Text('Delete'),
            ),
        ],
      ),
    );
  }

  void _openReverseJournalDialog(JournalEntryModel entry) {
    final store = ApexScope.of(context).apexStore;
    if (entry.status.toLowerCase() == 'reversed') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${entry.referenceNumber} has already been reversed.')),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AccountReverseJournalModal(
        entry: entry,
        onSaved: (reason) async {
          final res = await store.reverseJournal(entry.id, reason);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Reversal posted for ${entry.referenceNumber}.' : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (_selectedAccount != null) {
          final latest = store.chartOfAccounts.cast<AccountModel?>().firstWhere(
                (a) => a?.id == _selectedAccount!.id || a?.code == _selectedAccount!.code,
                orElse: () => _selectedAccount,
              );
          return _buildAccountSubpage(latest ?? _selectedAccount!);
        }

        return _buildCompactAccountsList();
      },
    );
  }

  Widget _buildCompactAccountsList() {
    final store = ApexScope.of(context).apexStore;
    final canManage = ApexScope.of(context).authService.hasPermission('accounting.accounts.manage');

    final q = _searchQuery.toLowerCase();
    final includeGlAccounts = _selectedCategoryTab != 'Customer Ledgers' &&
        _selectedCategoryTab != 'Supplier Ledgers';

    final filteredAccounts = !includeGlAccounts
        ? <AccountModel>[]
        : store.chartOfAccounts.where((a) {
            final matchesCat = _selectedCategoryTab == 'All' ||
                a.category.toLowerCase().startsWith(_selectedCategoryTab.toLowerCase().substring(0, 3));
            final matchesSearch = a.name.toLowerCase().contains(q) ||
                a.code.toLowerCase().contains(q) ||
                'acc-${a.code}'.contains(q);
            final matchesDate = matchesDateRange(a.createdAt, _overviewDateRange);
            return matchesCat && matchesSearch && matchesDate;
          }).toList();

    final includeCustSub = _selectedCategoryTab == 'All' || _selectedCategoryTab == 'Customer Ledgers';
    final includeSupSub = _selectedCategoryTab == 'All' || _selectedCategoryTab == 'Supplier Ledgers';

    final filteredSubledgers = <({PartyModel party, String ledgerType, String code, String name, double balance})>[];
    if (includeCustSub || includeSupSub) {
      for (final p in store.parties) {
        if (includeCustSub && p.isCustomer) {
          final code = p.customerLedger?.code ?? 'AR-${p.id.substring(0, p.id.length.clamp(0, 4)).toUpperCase()}';
          final name = p.customerLedger?.name ?? '${p.name} (Receivable)';
          if (q.isEmpty ||
              name.toLowerCase().contains(q) ||
              p.name.toLowerCase().contains(q) ||
              code.toLowerCase().contains(q)) {
            filteredSubledgers.add((
              party: p,
              ledgerType: 'CUSTOMER',
              code: code,
              name: name,
              balance: p.receivableBalance,
            ));
          }
        }
        if (includeSupSub && p.isSupplier) {
          final code = p.supplierLedger?.code ?? 'AP-${p.id.substring(0, p.id.length.clamp(0, 4)).toUpperCase()}';
          final name = p.supplierLedger?.name ?? '${p.name} (Payable)';
          if (q.isEmpty ||
              name.toLowerCase().contains(q) ||
              p.name.toLowerCase().contains(q) ||
              code.toLowerCase().contains(q)) {
            filteredSubledgers.add((
              party: p,
              ledgerType: 'SUPPLIER',
              code: code,
              name: name,
              balance: p.payableBalance,
            ));
          }
        }
      }
    }
    final totalItemCount = filteredAccounts.length + filteredSubledgers.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('General Ledgers & Accounts', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text(
                    'Compact overview of all active ledgers. Click any card to inspect its T-Account entries.',
                    style: AppTypography.bodySecondary,
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                children: [
                  OutlinedButton.icon(
                    onPressed: _refreshing ? null : _refresh,
                    icon: _refreshing
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 16),
                    label: Text(_refreshing ? 'Refreshing...' : 'Refresh'),
                  ),
                  if (canManage)
                    ElevatedButton.icon(
                      onPressed: _openCreateAccountDialog,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Create Ledger Account'),
                    ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),

          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Wrap(
              spacing: 14,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 300,
                  child: TextField(
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: const InputDecoration(
                      hintText: 'Search ledger by name or code (e.g. 1010)...',
                      prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                DateRangeFilterButton(
                  selectedRange: _overviewDateRange,
                  onChanged: (range) => setState(() => _overviewDateRange = range),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    'All',
                    'Assets',
                    'Liabilities',
                    'Equity',
                    'Revenue',
                    'Expenses',
                    'Customer Ledgers',
                    'Supplier Ledgers',
                  ].map((cat) {
                    final isSel = _selectedCategoryTab == cat;
                    return ChoiceChip(
                      label: Text(cat),
                      selected: isSel,
                      onSelected: (_) => setState(() => _selectedCategoryTab = cat),
                      backgroundColor: AppColors.surface,
                      selectedColor: AppColors.primaryAccentLight,
                      labelStyle: AppTypography.buttonText.copyWith(
                        color: isSel ? AppColors.primaryAccent : AppColors.secondaryText,
                        fontSize: 12,
                      ),
                      side: BorderSide(color: isSel ? AppColors.primaryAccent : AppColors.border),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          if (totalItemCount == 0)
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text('No ledger accounts match the current filter.', style: AppTypography.bodySecondary),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final crossAxisCount = constraints.maxWidth > 1100 ? 3 : (constraints.maxWidth > 700 ? 2 : 1);
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    mainAxisExtent: 122,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: totalItemCount,
                  itemBuilder: (context, idx) {
                    if (idx >= filteredAccounts.length) {
                      final sub = filteredSubledgers[idx - filteredAccounts.length];
                      final isCust = sub.ledgerType == 'CUSTOMER';
                      final accent = isCust ? AppColors.information : AppColors.warning;
                      return InkWell(
                        onTap: () => PartyDetailDialog.show(
                          context,
                          party: sub.party,
                          initialLedgerType: sub.ledgerType,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Icon(
                                  isCust ? Icons.person_outline_rounded : Icons.local_shipping_outlined,
                                  color: accent,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            sub.code,
                                            style: AppTypography.metadata.copyWith(
                                              fontFamily: 'monospace',
                                              fontWeight: FontWeight.bold,
                                              fontSize: 10.5,
                                              color: accent,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            isCust ? 'AR Subledger' : 'AP Subledger',
                                            style: AppTypography.metadata.copyWith(fontSize: 10, color: accent),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      sub.name,
                                      style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      isCust ? 'Control: 1200 • Normal: DEBIT' : 'Control: 2010 • Normal: CREDIT',
                                      style: AppTypography.metadata.copyWith(fontSize: 11),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    CurrencyFormatter.formatBHD(sub.balance),
                                    style: AppTypography.financialMetricMedium.copyWith(fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'View Statement →',
                                    style: AppTypography.metadata.copyWith(
                                      fontSize: 10.5,
                                      color: AppColors.primaryAccent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    final acc = filteredAccounts[idx];
                    return InkWell(
                      onTap: () => setState(() {
                        _selectedAccount = acc;
                        _txSourceFilter = 'All';
                      }),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: acc.isActive ? AppColors.border : AppColors.borderSubtle),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: _getCategoryColor(acc.category).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Icon(
                                _getCategoryIcon(acc.category),
                                color: _getCategoryColor(acc.category),
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryAccentLight,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          'ACC-${acc.code}',
                                          style: AppTypography.metadata.copyWith(
                                            fontFamily: 'monospace',
                                            fontWeight: FontWeight.bold,
                                            fontSize: 10.5,
                                            color: AppColors.primaryAccent,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      if (!acc.isActive)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: AppColors.borderSubtle,
                                            borderRadius: BorderRadius.circular(3),
                                          ),
                                          child: const Text('Inactive', style: TextStyle(color: AppColors.secondaryText, fontSize: 9.5, fontWeight: FontWeight.bold)),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    acc.name,
                                    style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text('${acc.category} • Normal: ${acc.normalBalance}', style: AppTypography.metadata.copyWith(fontSize: 11)),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  CurrencyFormatter.formatBHD(acc.currentBalance),
                                  style: AppTypography.financialMetricMedium.copyWith(fontSize: 13.5),
                                ),
                                const SizedBox(height: 6),
                                if (canManage)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InkWell(
                                        onTap: () => _openEditAccountDialog(acc),
                                        child: const Padding(
                                          padding: EdgeInsets.all(3),
                                          child: Icon(Icons.edit_outlined, size: 16, color: AppColors.secondaryText),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      InkWell(
                                        onTap: () => _confirmDeleteAccount(acc),
                                        child: Padding(
                                          padding: const EdgeInsets.all(3),
                                          child: Icon(
                                            Icons.delete_outline,
                                            size: 16,
                                            color: acc.isSystem ? AppColors.mutedText : AppColors.danger,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildAccountSubpage(AccountModel account) {
    final store = ApexScope.of(context).apexStore;

    final List<_LedgerTx> txList = [];
    for (final je in store.journalEntries) {
      for (final line in je.lines) {
        if (line.accountCode == account.code) {
          txList.add(_LedgerTx(
            entry: je,
            date: je.date,
            ref: je.referenceNumber,
            desc: je.description.isNotEmpty ? je.description : line.description,
            debit: line.debit,
            credit: line.credit,
            source: je.sourceTransaction,
          ));
        }
      }
    }

    final sources = <String>{'All', ...txList.map((t) => t.source)}.toList();
    final effectiveFilter = sources.contains(_txSourceFilter) ? _txSourceFilter : 'All';

    final now = DateTime.now();
    DateTime? filterStart;
    DateTime? filterEnd;
    if (_ledgerDateFilter == 'TODAY') {
      filterStart = DateTime(now.year, now.month, now.day);
      filterEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    } else if (_ledgerDateFilter == 'THIS_MONTH') {
      filterStart = DateTime(now.year, now.month, 1);
      filterEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
    } else if (_ledgerDateFilter == 'THIS_YEAR') {
      filterStart = DateTime(now.year, 1, 1);
      filterEnd = DateTime(now.year, 12, 31, 23, 59, 59);
    }

    final filteredTxs = txList.where((tx) {
      if (effectiveFilter != 'All' && tx.source != effectiveFilter) return false;
      if (_ledgerDateRange != null) {
        if (!matchesDateRange(tx.date, _ledgerDateRange)) return false;
      } else {
        if (filterStart != null && tx.date.isBefore(filterStart)) return false;
        if (filterEnd != null && tx.date.isAfter(filterEnd)) return false;
      }
      if (_ledgerSearchQuery.trim().isNotEmpty) {
        final q = _ledgerSearchQuery.toLowerCase();
        final matchesRef = tx.ref.toLowerCase().contains(q);
        final matchesDesc = tx.desc.toLowerCase().contains(q);
        final matchesSrc = tx.source.toLowerCase().contains(q);
        if (!matchesRef && !matchesDesc && !matchesSrc) return false;
      }
      return true;
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _selectedAccount = null),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back to Accounts'),
                  ),
                  const SizedBox(width: 16),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primaryAccentLight,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'ACC-${account.code}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.primaryAccent),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(account.name, style: AppTypography.pageHeading),
                          const SizedBox(width: 10),
                          StatusBadge(label: account.category, variant: BadgeVariant.information),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text('T-Account General Ledger • Normal Balance: ${account.normalBalance}', style: AppTypography.bodySecondary),
                    ],
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _openEditAccountDialog(account),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit Ledger'),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('Current Ledger Balance', style: AppTypography.metadata),
                        Text(
                          CurrencyFormatter.formatBHD(account.currentBalance),
                          style: AppTypography.financialMetricMedium.copyWith(color: AppColors.primaryAccent),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 20),

          if (txList.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          onChanged: (val) => setState(() => _ledgerSearchQuery = val),
                          decoration: const InputDecoration(
                            hintText: 'Search ledger entries by ref #, description, or source...',
                            prefixIcon: Icon(Icons.search, size: 18, color: AppColors.secondaryText),
                            contentPadding: EdgeInsets.symmetric(vertical: 8),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      DateRangeFilterButton(
                        selectedRange: _ledgerDateRange,
                        onChanged: (range) => setState(() => _ledgerDateRange = range),
                      ),
                      const SizedBox(width: 10),
                      DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: effectiveFilter,
                          items: sources
                              .map((s) => DropdownMenuItem(value: s, child: Text('Source: $s')))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _txSourceFilter = val);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text('Date Filter: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11)),
                      const SizedBox(width: 6),
                      _buildDateChip('ALL', 'All Time'),
                      const SizedBox(width: 6),
                      _buildDateChip('TODAY', 'Today'),
                      const SizedBox(width: 6),
                      _buildDateChip('THIS_MONTH', 'This Month'),
                      const SizedBox(width: 6),
                      _buildDateChip('THIS_YEAR', 'This Year'),
                      const Spacer(),
                      Text('${filteredTxs.length} line(s) matching', style: AppTypography.metadata),
                    ],
                  ),
                ],
              ),
            ),

          const SizedBox(height: 16),

          AppCard(
            title: 'Transactions in Ledger (${account.code})',
            subtitle: 'Showing debits & credits posted to ${account.name}. Reverse inaccurate entries with an audit trail.',
            padding: EdgeInsets.zero,
            child: filteredTxs.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 42),
                    child: Center(
                      child: Column(
                        children: [
                          Icon(Icons.menu_book_outlined, size: 36, color: AppColors.mutedText),
                          const SizedBox(height: 8),
                          Text('No transactions posted to ${account.name} yet.', style: AppTypography.bodySecondary),
                        ],
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 960),
                      child: Table(
                        columnWidths: const {
                          0: FlexColumnWidth(1.3),
                          1: FlexColumnWidth(2.0),
                          2: FlexColumnWidth(3.3),
                          3: FlexColumnWidth(1.5),
                          4: FlexColumnWidth(1.5),
                          5: FlexColumnWidth(2.0),
                        },
                        children: [
                          TableRow(
                            decoration: const BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                            ),
                            children: [
                              Padding(padding: const EdgeInsets.all(12), child: Text('DATE', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('REFERENCE', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('DESCRIPTION', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('DEBIT', style: AppTypography.tableHeader, textAlign: TextAlign.right)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('CREDIT', style: AppTypography.tableHeader, textAlign: TextAlign.right)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('ACTION', style: AppTypography.tableHeader, textAlign: TextAlign.center)),
                            ],
                          ),
                          ...filteredTxs.map((tx) {
                            final isReversed = tx.entry.status.toLowerCase() == 'reversed';
                            return TableRow(
                              decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    '${tx.date.year}-${tx.date.month.toString().padLeft(2, '0')}-${tx.date.day.toString().padLeft(2, '0')}',
                                    style: AppTypography.metadata,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: InkWell(
                                    onTap: () {
                                      JournalEntryDetailModal.show(
                                        context,
                                        entry: tx.entry,
                                        onOpenInvoice: (inv) {
                                          final store = ApexScope.of(context).apexStore;
                                          final numStr = inv.invoiceNumber.trim();
                                          if (numStr.toUpperCase().startsWith('BILL-') ||
                                              numStr.toUpperCase().startsWith('PUR-')) {
                                            store.requestOpenPurchaseBill(numStr);
                                            widget.onNavigate?.call('purchases');
                                          } else {
                                            store.requestOpenInvoice(numStr);
                                            widget.onNavigate?.call('invoicing');
                                          }
                                        },
                                      );
                                    },
                                    child: Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          tx.ref,
                                          style: AppTypography.bodyMedium.copyWith(
                                            color: AppColors.primaryAccent,
                                            fontWeight: FontWeight.bold,
                                            decoration: TextDecoration.underline,
                                          ),
                                        ),
                                        if (tx.entry.sourceTransaction == 'INVOICE' ||
                                            tx.ref.startsWith('INV-') ||
                                            tx.desc.toLowerCase().contains('invoice'))
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: AppColors.primaryAccent.withValues(alpha: 0.1),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: const Text('Invoice', style: TextStyle(fontSize: 10, color: AppColors.primaryAccent, fontWeight: FontWeight.w600)),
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
                                      Text(tx.desc, style: AppTypography.bodyMedium),
                                      Text('Source: ${tx.source} • ${tx.entry.status}', style: AppTypography.metadata.copyWith(fontSize: 10)),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    tx.debit > 0 ? CurrencyFormatter.formatBHD(tx.debit) : '—',
                                    textAlign: TextAlign.right,
                                    style: AppTypography.financialTableAmount,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    tx.credit > 0 ? CurrencyFormatter.formatBHD(tx.credit) : '—',
                                    textAlign: TextAlign.right,
                                    style: AppTypography.financialTableAmount,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Center(
                                    child: isReversed
                                        ? const StatusBadge(label: 'Reversed', variant: BadgeVariant.neutral)
                                        : Wrap(
                                            alignment: WrapAlignment.center,
                                            spacing: 2,
                                            runSpacing: 2,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              if (ApexScope.of(context).authService.hasPermission('accounting.journal.edit'))
                                                IconButton(
                                                  tooltip: 'Edit Journal Entry',
                                                  onPressed: () => EditJournalEntryModal.show(context, entry: tx.entry),
                                                  icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.primaryAccent),
                                                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                                  padding: EdgeInsets.zero,
                                                ),
                                              TextButton.icon(
                                                style: TextButton.styleFrom(
                                                  minimumSize: Size.zero,
                                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                                ),
                                                onPressed: () => _openReverseJournalDialog(tx.entry),
                                                icon: const Icon(Icons.undo, size: 15, color: AppColors.danger),
                                                label: const Text('Reverse', style: TextStyle(fontSize: 12, color: AppColors.danger)),
                                              ),
                                            ],
                                          ),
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
        ],
      ),
    );
  }

  Widget _buildDateChip(String key, String label) {
    final active = _ledgerDateFilter == key;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 10, color: active ? Colors.white : AppColors.primaryText)),
      selected: active,
      selectedColor: AppColors.primaryAccent,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      onSelected: (selected) {
        if (selected) {
          setState(() => _ledgerDateFilter = key);
        }
      },
    );
  }

  Color _getCategoryColor(String cat) {
    final lower = cat.toLowerCase();
    if (lower.startsWith('asset')) return AppColors.primaryAccent;
    if (lower.startsWith('liabilit')) return AppColors.warning;
    if (lower.startsWith('equit')) return AppColors.success;
    if (lower.startsWith('reven')) return const Color(0xFF10B981);
    return Colors.red;
  }

  IconData _getCategoryIcon(String cat) {
    final lower = cat.toLowerCase();
    if (lower.startsWith('asset')) return Icons.account_balance;
    if (lower.startsWith('liabilit')) return Icons.credit_card;
    if (lower.startsWith('equit')) return Icons.pie_chart_outline;
    if (lower.startsWith('reven')) return Icons.trending_up;
    return Icons.receipt_long;
  }
}

class _LedgerTx {
  final JournalEntryModel entry;
  final DateTime date;
  final String ref;
  final String desc;
  final double debit;
  final double credit;
  final String source;

  _LedgerTx({
    required this.entry,
    required this.date,
    required this.ref,
    required this.desc,
    required this.debit,
    required this.credit,
    required this.source,
  });
}

class _CreateAccountModal extends StatefulWidget {
  final String suggestedCode;
  final Future<void> Function(AccountModel account, double openingBalance) onCreated;

  const _CreateAccountModal({required this.suggestedCode, required this.onCreated});

  @override
  State<_CreateAccountModal> createState() => _CreateAccountModalState();
}

class _CreateAccountModalState extends State<_CreateAccountModal> {
  late final TextEditingController _codeCtrl;
  final _nameCtrl = TextEditingController();
  final _balanceCtrl = TextEditingController(text: '0.000');
  String _category = 'Asset';
  String _normalBalance = 'Debit';

  @override
  void initState() {
    super.initState();
    _codeCtrl = TextEditingController(text: widget.suggestedCode);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 480,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Create New Ledger Account', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeCtrl,
                    decoration: const InputDecoration(labelText: 'Account Code *', hintText: 'e.g. 1050'),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(labelText: 'Category *'),
                    items: const [
                      DropdownMenuItem(value: 'Asset', child: Text('Asset')),
                      DropdownMenuItem(value: 'Liability', child: Text('Liability')),
                      DropdownMenuItem(value: 'Equity', child: Text('Equity')),
                      DropdownMenuItem(value: 'Revenue', child: Text('Revenue')),
                      DropdownMenuItem(value: 'Expense', child: Text('Expense')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _category = val;
                          _normalBalance = (val == 'Asset' || val == 'Expense') ? 'Debit' : 'Credit';
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Account Name *', hintText: 'e.g. Petty Cash Vault'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _normalBalance,
                    decoration: const InputDecoration(labelText: 'Normal Balance *'),
                    items: const [
                      DropdownMenuItem(value: 'Debit', child: Text('Debit')),
                      DropdownMenuItem(value: 'Credit', child: Text('Credit')),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _normalBalance = val);
                    },
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: TextField(
                    controller: _balanceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Opening Balance (BHD)', suffixText: 'BHD'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () async {
                    final code = _codeCtrl.text.trim();
                    final name = _nameCtrl.text.trim();
                    final bal = double.tryParse(_balanceCtrl.text) ?? 0.0;
                    if (code.length < 2 || name.length < 2) return;

                    final acc = AccountModel(
                      code: code,
                      name: name,
                      category: _category,
                      normalBalance: _normalBalance,
                      currentBalance: bal,
                      createdAt: DateTime.now(),
                    );

                    Navigator.pop(context);
                    await widget.onCreated(acc, bal);
                  },
                  child: const Text('Create Account'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditAccountModal extends StatefulWidget {
  final AccountModel account;
  final String normalizedCategory;
  final Future<void> Function(String name, String category, String normalBalance, bool isActive) onSaved;

  const _EditAccountModal({
    required this.account,
    required this.normalizedCategory,
    required this.onSaved,
  });

  @override
  State<_EditAccountModal> createState() => _EditAccountModalState();
}

class _EditAccountModalState extends State<_EditAccountModal> {
  late final TextEditingController _nameCtrl;
  late String _category;
  late String _normalBalance;
  late bool _isActive;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.account.name);
    _category = widget.normalizedCategory;
    _normalBalance = widget.account.normalBalance == 'Credit' ? 'Credit' : 'Debit';
    _isActive = widget.account.isActive;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 480,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Edit Ledger: ACC-${widget.account.code}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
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
                  Expanded(
                    child: Text(
                      'Code ${widget.account.code} is an immutable ledger identifier.',
                      style: AppTypography.metadata,
                    ),
                  ),
                ],
              ),
            ),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Account Name *'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(labelText: 'Category *'),
                    items: const [
                      DropdownMenuItem(value: 'Asset', child: Text('Asset')),
                      DropdownMenuItem(value: 'Liability', child: Text('Liability')),
                      DropdownMenuItem(value: 'Equity', child: Text('Equity')),
                      DropdownMenuItem(value: 'Revenue', child: Text('Revenue')),
                      DropdownMenuItem(value: 'Expense', child: Text('Expense')),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _category = val);
                    },
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _normalBalance,
                    decoration: const InputDecoration(labelText: 'Normal Balance *'),
                    items: const [
                      DropdownMenuItem(value: 'Debit', child: Text('Debit')),
                      DropdownMenuItem(value: 'Credit', child: Text('Credit')),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _normalBalance = val);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Account Active'),
              value: _isActive,
              onChanged: widget.account.isSystem ? null : (v) => setState(() => _isActive = v),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () async {
                    final name = _nameCtrl.text.trim();
                    if (name.length < 2) return;
                    Navigator.pop(context);
                    await widget.onSaved(name, _category, _normalBalance, _isActive);
                  },
                  child: const Text('Save Changes'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountReverseJournalModal extends StatefulWidget {
  final JournalEntryModel entry;
  final Future<void> Function(String reason) onSaved;

  const _AccountReverseJournalModal({required this.entry, required this.onSaved});

  @override
  State<_AccountReverseJournalModal> createState() => _AccountReverseJournalModalState();
}

class _AccountReverseJournalModalState extends State<_AccountReverseJournalModal> {
  final _reasonCtrl = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 500,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Reverse Entry: ${widget.entry.referenceNumber}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            Text(widget.entry.description, style: AppTypography.bodySecondary),
            const SizedBox(height: 12),
            TextField(
              controller: _reasonCtrl,
              decoration: const InputDecoration(
                labelText: 'Mandatory Audit Reversal Reason * (min 3 chars)',
                hintText: 'e.g. Incorrect posting amount or wrong account',
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
                  onPressed: () async {
                    final reason = _reasonCtrl.text.trim();
                    if (reason.length < 3) return;
                    Navigator.pop(context);
                    await widget.onSaved(reason);
                  },
                  child: const Text('Post Reversal'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
