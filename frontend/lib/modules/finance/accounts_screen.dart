import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/status_badge.dart';

/// Accounts & Ledgers Screen:
/// - Compact view of all accounts/ledgers with unique ID badge (e.g. ACC-1010) and name.
/// - Ability to create new ledger accounts.
/// - Edit and delete actions with 3-day edit limit rule + permission override.
/// - Dedicated subpage for each individual ledger with drilldown to journal entries.
class AccountsLedgerScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const AccountsLedgerScreen({super.key, this.onNavigate});

  @override
  State<AccountsLedgerScreen> createState() => _AccountsLedgerScreenState();
}

class _AccountsLedgerScreenState extends State<AccountsLedgerScreen> {
  AccountModel? _selectedAccount;
  String _searchQuery = '';
  String _selectedCategoryTab = 'All';
  String _expenseCategoryFilter = 'All';

  void _openCreateAccountDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreateAccountModal(
        suggestedCode: '${1050 + store.chartOfAccounts.length * 10}',
        onCreated: (newAccount) async {
          final cat = newAccount.category.toLowerCase().startsWith('asset')
              ? 'ASSET'
              : newAccount.category.toLowerCase().startsWith('liab')
                  ? 'LIABILITY'
                  : newAccount.category.toLowerCase().startsWith('equ')
                      ? 'EQUITY'
                      : newAccount.category.toLowerCase().startsWith('rev')
                          ? 'REVENUE'
                          : 'EXPENSE';
          final res = await store.createAccount({
            'code': newAccount.code,
            'name': newAccount.name,
            'category': cat,
            'normalBalance': newAccount.normalBalance.toUpperCase(),
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success
                  ? 'Ledger account "${newAccount.name}" created.'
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
    final canEdit = store.canEditRecord(
      acc.createdAt,
      adminOverridePermission: 'accounting.accounts.manage',
    );

    if (!canEdit) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Permission Required'),
          content: const Text(
            'Modifying existing ledger accounts requires accounting.accounts.manage permission.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Account ${acc.code} is tracked atomically by the PostgreSQL Chart of Accounts.'),
      ),
    );
  }

  void _confirmDeleteAccount(AccountModel acc) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Posted Chart of Accounts cannot be deleted to preserve ledger audit integrity.'),
      ),
    );
  }

  void _openEditJournalDialog(String sourceRef) {
    final store = ApexScope.of(context).apexStore;
    if (store.journalEntries.isEmpty) return;
    final entry = store.journalEntries.firstWhere(
      (j) => j.referenceNumber == sourceRef || j.sourceTransaction == sourceRef,
      orElse: () => store.journalEntries.first,
    );

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AccountEditJournalModal(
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
    if (_selectedAccount != null) {
      return _buildAccountSubpage(_selectedAccount!);
    }

    return _buildCompactAccountsList();
  }

  // 1. Compact View of All Accounts
  Widget _buildCompactAccountsList() {
    final store = ApexScope.of(context).apexStore;
    final filteredAccounts = store.chartOfAccounts.where((a) {
      final matchesCat = _selectedCategoryTab == 'All' ||
          a.category.toLowerCase().startsWith(_selectedCategoryTab.toLowerCase().substring(0, 3));
      final matchesSearch = a.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          a.code.contains(_searchQuery) ||
          a.id.toLowerCase().contains(_searchQuery.toLowerCase());
      return matchesCat && matchesSearch;
    }).toList();

    return SingleChildScrollView(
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
                  Text('General Ledgers & Accounts', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text(
                    'Compact overview of all active ledgers referenced by name and ID. Tap any account to inspect details.',
                    style: AppTypography.bodySecondary,
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: _openCreateAccountDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Create Ledger Account'),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Search and Category Tabs
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: const InputDecoration(
                      hintText: 'Search ledger by account name, ID, or code...',
                      prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Wrap(
                  spacing: 6,
                  children: ['All', 'Assets', 'Liabilities', 'Equity', 'Revenue', 'Expenses'].map((cat) {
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

          // Compact Grid of Accounts
          LayoutBuilder(
            builder: (context, constraints) {
              final crossAxisCount = constraints.maxWidth > 1100 ? 3 : (constraints.maxWidth > 700 ? 2 : 1);
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  mainAxisExtent: 115,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                itemCount: filteredAccounts.length,
                itemBuilder: (context, idx) {
                  final acc = filteredAccounts[idx];
                  final isExpense = acc.category.toLowerCase().startsWith('expense');

                  return InkWell(
                    onTap: () => setState(() {
                      _selectedAccount = acc;
                      _expenseCategoryFilter = 'All';
                    }),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.all(12),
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
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryAccentLight,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        acc.id,
                                        style: AppTypography.metadata.copyWith(
                                          fontFamily: 'monospace',
                                          fontWeight: FontWeight.bold,
                                          fontSize: 10.5,
                                          color: AppColors.primaryAccent,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    if (isExpense)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: Colors.red.withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(3),
                                        ),
                                        child: const Text('Categorized', style: TextStyle(color: Colors.red, fontSize: 9.5, fontWeight: FontWeight.bold)),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  acc.name,
                                  style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text('Normal: ${acc.normalBalance}', style: AppTypography.metadata.copyWith(fontSize: 11)),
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
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  InkWell(
                                    onTap: () => _openEditAccountDialog(acc),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(Icons.edit_outlined, size: 16, color: AppColors.secondaryText),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: () => _confirmDeleteAccount(acc),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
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

  // 2. Dedicated Subpage for an Individual Ledger
  Widget _buildAccountSubpage(AccountModel account) {
    final isExpense = account.category.toLowerCase().startsWith('expense');
    final store = ApexScope.of(context).apexStore;

    final List<_LedgerTx> txList = [];
    for (final je in store.journalEntries) {
      for (final line in je.lines) {
        if (line.accountCode == account.code) {
          txList.add(_LedgerTx(
            date: je.date,
            ref: je.referenceNumber,
            desc: je.description,
            debit: line.debit,
            credit: line.credit,
            category: je.sourceTransaction,
          ));
        }
      }
    }

    final filteredTxs = txList.where((tx) {
      if (!isExpense || _expenseCategoryFilter == 'All') return true;
      return tx.category.toLowerCase().contains(_expenseCategoryFilter.toLowerCase());
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Back button & Ledger Subpage Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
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
                              account.id,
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

          const SizedBox(height: 24),

          // UNIQUE TO EXPENSE ACCOUNT: Subcategory Selector Filter
          if (isExpense) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.primaryAccentLight.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.primaryAccent.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.filter_alt_outlined, color: AppColors.primaryAccent, size: 20),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Expense Sub-Account Filter', style: AppTypography.cardHeading.copyWith(color: AppColors.primaryAccent, fontSize: 13)),
                      Text('Filter transactions by expense classification.', style: AppTypography.metadata),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _expenseCategoryFilter,
                        style: AppTypography.bodyMedium,
                        items: const [
                          DropdownMenuItem(value: 'All', child: Text('All Expense Sub-Accounts')),
                          DropdownMenuItem(value: 'Commercial Rent', child: Text('Rent')),
                          DropdownMenuItem(value: 'Salaries', child: Text('Salaries & Payroll')),
                          DropdownMenuItem(value: 'Utilities', child: Text('Utilities')),
                          DropdownMenuItem(value: 'Internet', child: Text('Internet & Telecom')),
                          DropdownMenuItem(value: 'Supplies', child: Text('Supplies')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _expenseCategoryFilter = val);
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],

          // Ledger Transactions Table
          AppCard(
            title: 'Transactions in Ledger',
            subtitle: 'Click any transaction to open and edit its corresponding Journal Entry directly.',
            padding: EdgeInsets.zero,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 880),
                child: Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.4),
                    1: FlexColumnWidth(1.8),
                    2: FlexColumnWidth(3.5),
                    3: FlexColumnWidth(2),
                    4: FlexColumnWidth(2),
                    5: FlexColumnWidth(1.2),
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
                            child: Text(tx.ref, style: AppTypography.bodyMedium.copyWith(color: AppColors.primaryAccent, fontWeight: FontWeight.bold)),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(tx.desc, style: AppTypography.bodyMedium),
                                if (isExpense) Text('Sub-category: ${tx.category}', style: AppTypography.metadata.copyWith(fontSize: 10)),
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
                              child: TextButton.icon(
                                onPressed: () => _openEditJournalDialog(tx.ref),
                                icon: const Icon(Icons.edit_note, size: 16),
                                label: const Text('Edit JE', style: TextStyle(fontSize: 12)),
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
  final DateTime date;
  final String ref;
  final String desc;
  final double debit;
  final double credit;
  final String category;

  _LedgerTx({
    required this.date,
    required this.ref,
    required this.desc,
    required this.debit,
    required this.credit,
    required this.category,
  });
}

class _CreateAccountModal extends StatefulWidget {
  final String suggestedCode;
  final Future<void> Function(AccountModel account) onCreated;

  const _CreateAccountModal({required this.suggestedCode, required this.onCreated});

  @override
  State<_CreateAccountModal> createState() => _CreateAccountModalState();
}

class _CreateAccountModalState extends State<_CreateAccountModal> {
  late final TextEditingController _codeCtrl;
  final _nameCtrl = TextEditingController();
  final _balanceCtrl = TextEditingController(text: '0.000');
  String _category = 'Assets';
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
                    value: _category,
                    decoration: const InputDecoration(labelText: 'Category *'),
                    items: const [
                      DropdownMenuItem(value: 'Assets', child: Text('Assets')),
                      DropdownMenuItem(value: 'Liabilities', child: Text('Liabilities')),
                      DropdownMenuItem(value: 'Equity', child: Text('Equity')),
                      DropdownMenuItem(value: 'Revenue', child: Text('Revenue')),
                      DropdownMenuItem(value: 'Expenses', child: Text('Expenses')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _category = val;
                          _normalBalance = (val == 'Assets' || val == 'Expenses') ? 'Debit' : 'Credit';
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
                    value: _normalBalance,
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
                    keyboardType: TextInputType.number,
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
                  onPressed: () {
                    final code = _codeCtrl.text.trim();
                    final name = _nameCtrl.text.trim();
                    final bal = double.tryParse(_balanceCtrl.text) ?? 0.0;
                    if (code.isEmpty || name.isEmpty) return;

                    final acc = AccountModel(
                      id: 'ACC-$code',
                      code: code,
                      name: name,
                      category: _category,
                      normalBalance: _normalBalance,
                      currentBalance: bal,
                      createdAt: DateTime.now(),
                    );

                    widget.onCreated(acc);
                    Navigator.pop(context);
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
  final Function(String name, String category, String normalBalance) onSaved;

  const _EditAccountModal({required this.account, required this.onSaved});

  @override
  State<_EditAccountModal> createState() => _EditAccountModalState();
}

class _EditAccountModalState extends State<_EditAccountModal> {
  late final TextEditingController _nameCtrl;
  late String _category;
  late String _normalBalance;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.account.name);
    _category = widget.account.category;
    _normalBalance = widget.account.normalBalance;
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
                Text('Edit Ledger: ${widget.account.id}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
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
                  Text('Account Code & ID (${widget.account.id}) are immutable system identifiers.', style: AppTypography.metadata),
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
                    value: _category,
                    decoration: const InputDecoration(labelText: 'Category *'),
                    items: const [
                      DropdownMenuItem(value: 'Assets', child: Text('Assets')),
                      DropdownMenuItem(value: 'Liabilities', child: Text('Liabilities')),
                      DropdownMenuItem(value: 'Equity', child: Text('Equity')),
                      DropdownMenuItem(value: 'Revenue', child: Text('Revenue')),
                      DropdownMenuItem(value: 'Expenses', child: Text('Expenses')),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _category = val);
                    },
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _normalBalance,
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
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () {
                    final name = _nameCtrl.text.trim();
                    if (name.isEmpty) return;
                    widget.onSaved(name, _category, _normalBalance);
                    Navigator.pop(context);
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

class _AccountEditJournalModal extends StatefulWidget {
  final JournalEntryModel entry;
  final Future<void> Function(String reason) onSaved;

  const _AccountEditJournalModal({required this.entry, required this.onSaved});

  @override
  State<_AccountEditJournalModal> createState() => _AccountEditJournalModalState();
}

class _AccountEditJournalModalState extends State<_AccountEditJournalModal> {
  late TextEditingController _descCtrl;
  late TextEditingController _reasonCtrl;

  @override
  void initState() {
    super.initState();
    _descCtrl = TextEditingController(text: widget.entry.description);
    _reasonCtrl = TextEditingController();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 520,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Edit Journal Entry: ${widget.entry.referenceNumber}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(labelText: 'Description / Narration *'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reasonCtrl,
              decoration: const InputDecoration(labelText: 'Mandatory Audit Correction Reason *'),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () async {
                    if (_descCtrl.text.trim().isEmpty || _reasonCtrl.text.trim().isEmpty) return;
                    final reason = _reasonCtrl.text.trim();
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
