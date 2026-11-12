import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/status_badge.dart';

/// Chart of Accounts Screen adhering to updated V1.1 specifications.
class ChartOfAccountsScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const ChartOfAccountsScreen({super.key, this.onNavigate});

  @override
  State<ChartOfAccountsScreen> createState() => _ChartOfAccountsScreenState();
}

class _ChartOfAccountsScreenState extends State<ChartOfAccountsScreen> {
  String _selectedCategory = 'All';
  String _searchQuery = '';
  bool _refreshing = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await ApexScope.of(context).apexStore.loadAccounting();
    if (mounted) setState(() => _refreshing = false);
  }

  void _openAddAccountDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      builder: (ctx) => _AddAccountModal(
        suggestedCode: '${1050 + store.chartOfAccounts.length * 10}',
        onAccountAdded: (newAcc, openingBalance) async {
          final res = await store.createAccount({
            'code': newAcc.code,
            'name': newAcc.name,
            'category': newAcc.category.toUpperCase(),
            'normalBalance': newAcc.normalBalance.toUpperCase(),
            if (openingBalance > 0) 'openingBalance': openingBalance,
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success
                  ? 'Account ${newAcc.code} - ${newAcc.name} saved to general ledger.'
                  : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
            ),
          );
        },
      ),
    );
  }

  void _openEditAccountDialog(AccountModel acc) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      builder: (ctx) => _EditCoaAccountModal(
        account: acc,
        onSaved: (name, isActive) async {
          final res = await store.updateAccount(acc.id, {
            'name': name,
            'isActive': isActive,
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Updated ${acc.code} - $name' : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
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
        title: Text('Delete Account ${acc.code}?'),
        content: Text(
          acc.isSystem
              ? '${acc.code} (${acc.name}) is a protected system control account and cannot be deleted.'
              : 'Remove "${acc.code} - ${acc.name}" from Chart of Accounts? Accounts with posted journal lines must be deactivated via Edit instead.',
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
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res.success ? 'Account ${acc.code} deleted.' : res.message),
                    backgroundColor: res.success ? AppColors.success : AppColors.danger,
                  ),
                );
              },
              child: const Text('Delete'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final auth = ApexScope.of(context).authService;
    final canManage = auth.hasPermission('accounting.accounts.manage');

    final filteredAccounts = store.chartOfAccounts.where((a) {
      final matchesCat = _selectedCategory == 'All' ||
          a.category.toLowerCase() == _selectedCategory.toLowerCase();
      final matchesSearch = a.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          a.code.toLowerCase().contains(_searchQuery.toLowerCase());
      return matchesCat && matchesSearch;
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
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Chart of Accounts (COA)', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Official general ledger accounts hierarchy, normal balances, and live PostgreSQL totals.', style: AppTypography.bodySecondary),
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
                      onPressed: _openAddAccountDialog,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add Account / Subledger'),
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
                  width: 320,
                  child: TextField(
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: const InputDecoration(
                      hintText: 'Search account code or name...',
                      prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: ['All', 'Asset', 'Liability', 'Equity', 'Revenue', 'Expense'].map((cat) {
                    final isSelected = _selectedCategory == cat;
                    return ChoiceChip(
                      label: Text(cat),
                      selected: isSelected,
                      onSelected: (_) => setState(() => _selectedCategory = cat),
                      backgroundColor: AppColors.surface,
                      selectedColor: AppColors.primaryAccentLight,
                      labelStyle: AppTypography.buttonText.copyWith(
                        color: isSelected ? AppColors.primaryAccent : AppColors.secondaryText,
                        fontSize: 12,
                      ),
                      side: BorderSide(color: isSelected ? AppColors.primaryAccent : AppColors.border),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          AppCard(
            padding: EdgeInsets.zero,
            child: filteredAccounts.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Center(
                      child: Text('No ledger accounts match the current filter.', style: AppTypography.bodySecondary),
                    ),
                  )
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 1040),
                      child: Table(
                        columnWidths: const {
                          0: FlexColumnWidth(1.0),
                          1: FlexColumnWidth(3.2),
                          2: FlexColumnWidth(1.3),
                          3: FlexColumnWidth(1.2),
                          4: FlexColumnWidth(1.8),
                          5: FlexColumnWidth(1.1),
                          6: FlexColumnWidth(1.4),
                        },
                        children: [
                          TableRow(
                            decoration: const BoxDecoration(
                              color: AppColors.tableHeaderBackground,
                              border: Border(bottom: BorderSide(color: AppColors.border)),
                            ),
                            children: [
                              Padding(padding: const EdgeInsets.all(12), child: Text('CODE', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('ACCOUNT NAME', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('CATEGORY', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('NORMAL BAL', style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('CURRENT BALANCE (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('STATUS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                              Padding(padding: const EdgeInsets.all(12), child: Text('ACTIONS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                            ],
                          ),
                          ...filteredAccounts.map((acc) {
                            return TableRow(
                              decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(acc.code, style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.bold, color: AppColors.primaryAccent)),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Icon(
                                        acc.category == 'Asset'
                                            ? Icons.account_balance_outlined
                                            : (acc.category == 'Liability'
                                                ? Icons.credit_card_outlined
                                                : (acc.category == 'Equity'
                                                    ? Icons.pie_chart_outline
                                                    : (acc.category == 'Revenue' ? Icons.trending_up : Icons.trending_down))),
                                        size: 16,
                                        color: AppColors.secondaryText,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(acc.name, style: AppTypography.bodyMedium)),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: _getCategoryColor(acc.category).withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      acc.category,
                                      style: AppTypography.metadata.copyWith(color: _getCategoryColor(acc.category), fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(acc.normalBalance, style: AppTypography.metadata),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    CurrencyFormatter.formatBHD(acc.currentBalance),
                                    textAlign: TextAlign.right,
                                    style: AppTypography.financialTableAmount.copyWith(
                                      color: acc.currentBalance >= 0 ? AppColors.primaryText : AppColors.danger,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Center(
                                    child: StatusBadge(
                                      label: acc.isActive ? 'Active' : 'Inactive',
                                      variant: acc.isActive ? BadgeVariant.success : BadgeVariant.neutral,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (canManage) ...[
                                        IconButton(
                                          tooltip: 'Edit Account',
                                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                          padding: EdgeInsets.zero,
                                          icon: const Icon(Icons.edit_outlined, size: 17, color: AppColors.secondaryText),
                                          onPressed: () => _openEditAccountDialog(acc),
                                        ),
                                        IconButton(
                                          tooltip: acc.isSystem ? 'System Account (Protected)' : 'Delete Unused Account',
                                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                          padding: EdgeInsets.zero,
                                          icon: Icon(
                                            Icons.delete_outline,
                                            size: 17,
                                            color: acc.isSystem ? AppColors.mutedText : AppColors.danger,
                                          ),
                                          onPressed: () => _confirmDeleteAccount(acc),
                                        ),
                                      ] else
                                        const Flexible(
                                          child: Text(
                                            'View only',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 11, color: AppColors.mutedText),
                                          ),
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
        ],
      ),
    );
  }

  Color _getCategoryColor(String cat) {
    switch (cat.toLowerCase()) {
      case 'asset':
        return AppColors.primaryAccent;
      case 'liability':
        return AppColors.warning;
      case 'equity':
        return Colors.teal;
      case 'revenue':
        return AppColors.success;
      case 'expense':
        return AppColors.danger;
      default:
        return AppColors.secondaryText;
    }
  }
}

class _AddAccountModal extends StatefulWidget {
  final String suggestedCode;
  final Future<void> Function(AccountModel newAcc, double openingBalance) onAccountAdded;

  const _AddAccountModal({required this.suggestedCode, required this.onAccountAdded});

  @override
  State<_AddAccountModal> createState() => _AddAccountModalState();
}

class _AddAccountModalState extends State<_AddAccountModal> {
  late final TextEditingController _codeCtrl;
  final _nameCtrl = TextEditingController();
  final _openingBalCtrl = TextEditingController(text: '0.000');
  String _category = 'Expense';
  String _normalBal = 'Debit';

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
                Text('Add General Ledger Account', style: AppTypography.sectionHeading),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeCtrl,
                    decoration: const InputDecoration(labelText: 'Account Code *', hintText: 'e.g. 6080'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(labelText: 'Category *'),
                    items: ['Asset', 'Liability', 'Equity', 'Revenue', 'Expense']
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (val) {
                      setState(() {
                        _category = val ?? _category;
                        _normalBal = (_category == 'Asset' || _category == 'Expense') ? 'Debit' : 'Credit';
                      });
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Account Name *', hintText: 'e.g. Software & Subscriptions'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _normalBal,
                    decoration: const InputDecoration(labelText: 'Normal Balance'),
                    items: ['Debit', 'Credit'].map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
                    onChanged: (val) => setState(() => _normalBal = val ?? _normalBal),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _openingBalCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Opening Balance (BHD)', suffixText: 'BHD'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () async {
                    final code = _codeCtrl.text.trim();
                    final name = _nameCtrl.text.trim();
                    final openBal = double.tryParse(_openingBalCtrl.text.trim()) ?? 0.0;
                    if (code.length < 2 || name.length < 2) return;

                    final acc = AccountModel(
                      code: code,
                      name: name,
                      category: _category,
                      normalBalance: _normalBal,
                      currentBalance: openBal,
                    );
                    Navigator.pop(context);
                    await widget.onAccountAdded(acc, openBal);
                  },
                  child: const Text('Save Account'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditCoaAccountModal extends StatefulWidget {
  final AccountModel account;
  final Future<void> Function(String name, bool isActive) onSaved;

  const _EditCoaAccountModal({required this.account, required this.onSaved});

  @override
  State<_EditCoaAccountModal> createState() => _EditCoaAccountModalState();
}

class _EditCoaAccountModalState extends State<_EditCoaAccountModal> {
  late final TextEditingController _nameCtrl;
  late bool _isActive;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.account.name);
    _isActive = widget.account.isActive;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 440,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Edit Account ${widget.account.code}', style: AppTypography.sectionHeading),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Account Name *'),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Account Active'),
              subtitle: Text(widget.account.isSystem
                  ? 'System control accounts remain active'
                  : 'Inactive accounts cannot receive new journal postings'),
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
                    await widget.onSaved(name, _isActive);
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
