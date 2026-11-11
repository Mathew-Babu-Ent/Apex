import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/services/apex_store.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';

/// Banking & Cash Management Page.
/// Features a dynamic "Banking Overview" dashboard subpage that tracks all liquid funds:
/// Bank accounts, Cash drawers, and user-created liquid accounts.
class BankingScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const BankingScreen({super.key, this.onNavigate});

  @override
  State<BankingScreen> createState() => _BankingScreenState();
}

class _BankingScreenState extends State<BankingScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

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

  List<_BankTransaction> _deriveLiquidTransactions(ApexStore store) {
    final list = <_BankTransaction>[];
    for (final je in store.journalEntries) {
      for (final line in je.lines) {
        final code = line.accountCode;
        final lower = line.accountName.toLowerCase();
        if (code == '1010' || code == '1020' || code == '1030' || lower.contains('cash') || lower.contains('bank')) {
          final signed = line.debit > 0 ? line.debit : -line.credit;
          list.add(_BankTransaction(
            id: '${je.id}_$code',
            date: je.date,
            description: je.description,
            account: '${line.accountCode} ${line.accountName}',
            amount: signed,
            isCredit: line.debit > 0,
            reference: je.referenceNumber,
            status: je.status,
          ));
        }
      }
    }
    return list;
  }

  List<AccountModel> _getLiquidAccounts() {
    final store = ApexScope.of(context).apexStore;
    return store.chartOfAccounts.where((a) {
      if (!a.category.toLowerCase().startsWith('asset')) return false;
      final code = a.code;
      final name = a.name.toLowerCase();
      return code == '1010' || code == '1020' || code == '1030' || name.contains('cash') || name.contains('bank');
    }).toList();
  }

  void _openTransferModal() {
    final store = ApexScope.of(context).apexStore;
    final liquidAccounts = _getLiquidAccounts();
    if (liquidAccounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('At least two liquid accounts are required for transfers.')),
      );
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _InternalTransferModal(
        liquidAccounts: liquidAccounts,
        onTransfer: (fromCode, toCode, amount, note) async {
          final res = await store.transferLiquidity(
            fromCode: fromCode,
            toCode: toCode,
            amount: amount,
            description: note,
          );
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Transferred ${CurrencyFormatter.formatBHD(amount)} successfully.' : res.message),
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
    final liquidAccounts = _getLiquidAccounts();
    final transactions = _deriveLiquidTransactions(store);
    final totalLiquidity = liquidAccounts.fold(0.0, (sum, a) => sum + a.currentBalance);

    final bankAcc = liquidAccounts.firstWhere(
      (a) => a.code == '1020' || a.name.toLowerCase().contains('bank'),
      orElse: () => AccountModel(code: '1020', name: 'Bank', category: 'Assets', normalBalance: 'Debit', currentBalance: 0),
    );

    final cashAcc = liquidAccounts.firstWhere(
      (a) => a.code == '1010' || a.name.toLowerCase().contains('cash'),
      orElse: () => AccountModel(code: '1010', name: 'Cash', category: 'Assets', normalBalance: 'Debit', currentBalance: 0),
    );

    final otherLiquidAccounts = liquidAccounts.where((a) => a.code != bankAcc.code && a.code != cashAcc.code).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Banking & Liquid Funds', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text(
                    'Monitor connected bank accounts, cash registers, liquidity ratios, and fund movements.',
                    style: AppTypography.bodySecondary,
                  ),
                ],
              ),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => widget.onNavigate?.call('accounts'),
                    icon: const Icon(Icons.menu_book_outlined, size: 16),
                    label: const Text('Ledger Accounts'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _openTransferModal,
                    icon: const Icon(Icons.sync_alt, size: 18),
                    label: const Text('Transfer Funds'),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Two Tab View Selection (Banking Overview Dashboard & Statement/Transactions)
          Container(
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: AppColors.primaryAccent,
              unselectedLabelColor: AppColors.secondaryText,
              indicatorColor: AppColors.primaryAccent,
              indicatorWeight: 3,
              labelStyle: AppTypography.buttonText.copyWith(fontWeight: FontWeight.w600),
              tabs: const [
                Tab(icon: Icon(Icons.dashboard_outlined, size: 18), text: 'Banking Overview (Dashboard)'),
                Tab(icon: Icon(Icons.receipt_long_outlined, size: 18), text: 'Bank Transactions & Statements'),
              ],
            ),
          ),

          const SizedBox(height: 20),

          SizedBox(
            height: 780,
            child: TabBarView(
              controller: _tabController,
              children: [
                // SUBPAGE 1: Banking Overview Dashboard
                SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Dynamic Liquidity Cards
                      Row(
                        children: [
                          Expanded(
                            child: StatCard(
                              title: 'Total Liquid Funds',
                              amount: totalLiquidity,
                              comparisonPeriod: 'All Bank & Cash accounts',
                              icon: Icons.account_balance_wallet_outlined,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: StatCard(
                              title: 'Bank Balance',
                              amount: bankAcc.currentBalance,
                              comparisonPeriod: bankAcc.name,
                              icon: Icons.account_balance,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: StatCard(
                              title: 'Cash Balance',
                              amount: cashAcc.currentBalance,
                              comparisonPeriod: cashAcc.name,
                              icon: Icons.payments_outlined,
                            ),
                          ),
                          if (otherLiquidAccounts.isNotEmpty) ...[
                            const SizedBox(width: 14),
                            Expanded(
                              child: StatCard(
                                title: otherLiquidAccounts.first.name,
                                amount: otherLiquidAccounts.first.currentBalance,
                                comparisonPeriod: 'Custom Liquid Ledger',
                                icon: Icons.local_atm_outlined,
                              ),
                            ),
                          ],
                        ],
                      ),

                      const SizedBox(height: 24),

                      // Middle Row: Connected Bank Details & Liquidity Distribution Meter
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Primary Bank Details Card
                          Expanded(
                            flex: 3,
                            child: AppCard(
                              title: 'Primary Corporate Bank Account',
                              action: const StatusBadge(label: 'Connected & Active', variant: BadgeVariant.success),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryAccentLight,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: const Icon(Icons.account_balance, color: AppColors.primaryAccent, size: 22),
                                      ),
                                      const SizedBox(width: 14),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(bankAcc.name, style: AppTypography.sectionHeading.copyWith(fontSize: 16)),
                                          Text('Commercial Checking Account • Corporate Branch', style: AppTypography.metadata),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  const Divider(height: 1, color: AppColors.borderSubtle),
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 20,
                                    runSpacing: 10,
                                    alignment: WrapAlignment.spaceBetween,
                                    children: [
                                      _buildInfoCol('IBAN NUMBER', 'GB29 NABB 6016 1331 9268 19'),
                                      _buildInfoCol('SWIFT / BIC', 'NCBKUS33'),
                                      _buildInfoCol('CURRENCY', 'BHD (Operating Currency)'),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),

                          const SizedBox(width: 20),

                          // Dynamic Liquidity Distribution Meter
                          Expanded(
                            flex: 2,
                            child: AppCard(
                              title: 'Liquidity Distribution',
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: liquidAccounts.map((acc) {
                                  final pct = totalLiquidity > 0 ? (acc.currentBalance / totalLiquidity) : 0.0;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(acc.name, style: AppTypography.metadata),
                                            Text(
                                              '${(pct * 100).toStringAsFixed(1)}% (${CurrencyFormatter.formatBHD(acc.currentBalance)})',
                                              style: AppTypography.financialTableAmount,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        LinearProgressIndicator(
                                          value: pct.clamp(0.0, 1.0),
                                          color: acc.code == '1020' ? AppColors.primaryAccent : AppColors.success,
                                          backgroundColor: AppColors.surfaceSubtle,
                                          minHeight: 8,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // Fast Transfer CTA & Liquid Account Summary Table
                      AppCard(
                        title: 'All Active Liquid Accounts',
                        action: OutlinedButton.icon(
                          onPressed: _openTransferModal,
                          icon: const Icon(Icons.swap_horiz, size: 16),
                          label: const Text('Instant Transfer'),
                        ),
                        child: Column(
                          children: liquidAccounts.map((acc) {
                            return Material(
                              color: Colors.transparent,
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  radius: 18,
                                  backgroundColor: acc.code == '1020' ? AppColors.primaryAccentLight : AppColors.successLight,
                                  child: Icon(
                                    acc.code == '1020' ? Icons.account_balance : Icons.payments_outlined,
                                    size: 18,
                                    color: acc.code == '1020' ? AppColors.primaryAccent : AppColors.success,
                                  ),
                                ),
                                title: Text(acc.name, style: AppTypography.bodyMedium),
                                subtitle: Text('Ledger Code: ${acc.id} • Balance: ${acc.normalBalance}', style: AppTypography.metadata),
                                trailing: Text(
                                  CurrencyFormatter.formatBHD(acc.currentBalance),
                                  style: AppTypography.financialTableAmount.copyWith(
                                    fontSize: 15,
                                    color: AppColors.primaryAccent,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ),
                ),

                // SUBPAGE 2: Bank Transactions & Statements
                SingleChildScrollView(
                  child: AppCard(
                    title: 'Settled & Pending Transactions',
                    action: OutlinedButton.icon(
                      onPressed: () {},
                      icon: const Icon(Icons.file_download_outlined, size: 16),
                      label: const Text('Export CSV'),
                    ),
                    child: Table(
                      columnWidths: const {
                        0: FlexColumnWidth(1.2),
                        1: FlexColumnWidth(2.5),
                        2: FlexColumnWidth(1.8),
                        3: FlexColumnWidth(1.4),
                        4: FlexColumnWidth(1.1),
                      },
                      children: [
                        TableRow(
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                          ),
                          children: [
                            Padding(padding: const EdgeInsets.all(12), child: Text('DATE', style: AppTypography.tableHeader)),
                            Padding(padding: const EdgeInsets.all(12), child: Text('DESCRIPTION', style: AppTypography.tableHeader)),
                            Padding(padding: const EdgeInsets.all(12), child: Text('ACCOUNT', style: AppTypography.tableHeader)),
                            Padding(padding: const EdgeInsets.all(12), child: Text('AMOUNT', style: AppTypography.tableHeader, textAlign: TextAlign.right)),
                            Padding(padding: const EdgeInsets.all(12), child: Text('STATUS', style: AppTypography.tableHeader, textAlign: TextAlign.center)),
                          ],
                        ),
                        ...transactions.map((tx) {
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
                                child: Text(tx.description, style: AppTypography.bodyMedium),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(tx.account, style: AppTypography.metadata),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  '${tx.isCredit ? '+' : ''}${CurrencyFormatter.formatBHD(tx.amount)}',
                                  textAlign: TextAlign.right,
                                  style: AppTypography.financialTableAmount.copyWith(
                                    color: tx.isCredit ? AppColors.success : AppColors.danger,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: Center(
                                  child: StatusBadge(
                                    label: tx.status,
                                    variant: tx.status == 'Reconciled' ? BadgeVariant.success : BadgeVariant.warning,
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
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCol(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.tableHeader.copyWith(fontSize: 10)),
        const SizedBox(height: 3),
        Text(value, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
      ],
    );
  }
}

class _BankTransaction {
  final String id;
  final DateTime date;
  final String description;
  final String account;
  final double amount;
  final bool isCredit;
  final String reference;
  final String status;

  _BankTransaction({
    required this.id,
    required this.date,
    required this.description,
    required this.account,
    required this.amount,
    required this.isCredit,
    required this.reference,
    required this.status,
  });
}

class _InternalTransferModal extends StatefulWidget {
  final List<AccountModel> liquidAccounts;
  final Function(String fromCode, String toCode, double amount, String note) onTransfer;

  const _InternalTransferModal({required this.liquidAccounts, required this.onTransfer});

  @override
  State<_InternalTransferModal> createState() => _InternalTransferModalState();
}

class _InternalTransferModalState extends State<_InternalTransferModal> {
  late String _fromCode;
  late String _toCode;
  final _amountCtrl = TextEditingController(text: '200.000');
  final _noteCtrl = TextEditingController(text: 'Daily excess cash drawer deposit');

  @override
  void initState() {
    super.initState();
    _fromCode = widget.liquidAccounts.isNotEmpty ? widget.liquidAccounts.first.code : '1010';
    _toCode = widget.liquidAccounts.length > 1 ? widget.liquidAccounts[1].code : '1020';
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
                Row(
                  children: const [
                    Icon(Icons.sync_alt, color: AppColors.primaryAccent),
                    SizedBox(width: 8),
                    Text('Internal Liquidity Transfer', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ],
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _fromCode,
                    decoration: const InputDecoration(labelText: 'From Account'),
                    items: widget.liquidAccounts.map((a) {
                      return DropdownMenuItem(value: a.code, child: Text(a.name));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _fromCode = val;
                          if (_toCode == _fromCode) {
                            final other = widget.liquidAccounts.firstWhere((a) => a.code != _fromCode, orElse: () => widget.liquidAccounts.first);
                            _toCode = other.code;
                          }
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(Icons.arrow_forward, color: AppColors.secondaryText, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _toCode,
                    decoration: const InputDecoration(labelText: 'To Destination'),
                    items: widget.liquidAccounts.map((a) {
                      return DropdownMenuItem(value: a.code, child: Text(a.name));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _toCode = val;
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amountCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Transfer Amount (BHD) *', suffixText: 'BHD'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(labelText: 'Reference Memo *', hintText: 'e.g. End of day deposit'),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () {
                    final amt = double.tryParse(_amountCtrl.text) ?? 0.0;
                    if (amt <= 0 || _fromCode == _toCode) return;
                    widget.onTransfer(_fromCode, _toCode, amt, _noteCtrl.text.trim());
                    Navigator.pop(context);
                  },
                  child: const Text('Confirm Transfer'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
