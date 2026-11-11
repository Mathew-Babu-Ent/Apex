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

  void _openAddAccountDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      builder: (ctx) => _AddAccountModal(
        onAccountAdded: (newAcc) async {
          final res = await store.createAccount({
            'code': newAcc.code,
            'name': newAcc.name,
            'category': newAcc.category.toUpperCase(),
            'normalBalance': newAcc.normalBalance.toUpperCase(),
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

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final filteredAccounts = store.chartOfAccounts.where((a) {
      final matchesCat = _selectedCategory == 'All' || a.category == _selectedCategory;
      final matchesSearch = a.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          a.code.contains(_searchQuery);
      return matchesCat && matchesSearch;
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Chart of Accounts (COA)', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Official general ledger accounts hierarchy, normal balances, and current totals.', style: AppTypography.bodySecondary),
                ],
              ),
              ElevatedButton.icon(
                onPressed: _openAddAccountDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Account / Subledger'),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Filters Bar
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: const InputDecoration(
                      hintText: 'Search account code or name...',
                      prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                // Category Pills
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

          // Accounts Table
          AppCard(
            padding: EdgeInsets.zero,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 860),
                child: Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1.2),
                    1: FlexColumnWidth(3.5),
                    2: FlexColumnWidth(1.5),
                    3: FlexColumnWidth(1.4),
                    4: FlexColumnWidth(2),
                    5: FlexColumnWidth(1.2),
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
    switch (cat) {
      case 'Asset':
        return AppColors.primaryAccent;
      case 'Liability':
        return AppColors.warning;
      case 'Equity':
        return Colors.teal;
      case 'Revenue':
        return AppColors.success;
      case 'Expense':
        return AppColors.danger;
      default:
        return AppColors.secondaryText;
    }
  }
}

class _AddAccountModal extends StatefulWidget {
  final Function(AccountModel newAcc) onAccountAdded;

  const _AddAccountModal({required this.onAccountAdded});

  @override
  State<_AddAccountModal> createState() => _AddAccountModalState();
}

class _AddAccountModalState extends State<_AddAccountModal> {
  final _codeCtrl = TextEditingController(text: '6080');
  final _nameCtrl = TextEditingController();
  String _category = 'Expense';
  String _normalBal = 'Debit';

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
            DropdownButtonFormField<String>(
              initialValue: _normalBal,
              decoration: const InputDecoration(labelText: 'Normal Balance'),
              items: ['Debit', 'Credit'].map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
              onChanged: (val) => setState(() => _normalBal = val ?? _normalBal),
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
                    if (code.isEmpty || name.isEmpty) return;

                    final acc = AccountModel(
                      code: code,
                      name: name,
                      category: _category,
                      normalBalance: _normalBal,
                      currentBalance: 0.0,
                    );
                    Navigator.pop(context);
                    await widget.onAccountAdded(acc);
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
