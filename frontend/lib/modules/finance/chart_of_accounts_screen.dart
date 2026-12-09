import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/sync/data_refresh_notifier.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/status_badge.dart';
import 'coa_hierarchy_view.dart';

/// Chart of Accounts Screen adhering to updated V1.1 specifications.
class ChartOfAccountsScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const ChartOfAccountsScreen({super.key, this.onNavigate});

  @override
  State<ChartOfAccountsScreen> createState() => _ChartOfAccountsScreenState();
}

class _ChartOfAccountsScreenState extends State<ChartOfAccountsScreen> {
  AccountModel? _selectedAccount;
  String _currentSmartView = 'All Accounts';
  String _dateRangePreset = 'This Month';
  String _reportBasis = 'Accrual';
  final Set<String> _watchlistAccounts = {'1010', '1020', '1200', '2010', '4010', '5000'};
  String _selectedCategory = 'All';
  String _searchQuery = '';
  DateTimeRange? _accountDateRange;
  bool _refreshing = false;
  bool _triggeredInitialLoad = false;
  bool _showHierarchyTree = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_triggeredInitialLoad) {
      _triggeredInitialLoad = true;
      final store = ApexScope.of(context).apexStore;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (store.chartOfAccounts.isEmpty && !store.isLoadingAccounting) {
          store.loadAccounting();
        } else if (store.accountHierarchy == null) {
          store.loadAccountHierarchy();
        }
        if (store.parties.isEmpty && !store.isLoadingParties) {
          store.loadParties(role: 'ALL', includeInactive: false);
        }
      });
    }
  }

  (DateTime, DateTime) _getDateRange() {
    final now = DateTime.now();
    return switch (_dateRangePreset) {
      'Today' => (DateTime(now.year, now.month, now.day), DateTime(now.year, now.month, now.day, 23, 59, 59)),
      'This Week' => (now.subtract(Duration(days: now.weekday - 1)), DateTime(now.year, now.month, now.day, 23, 59, 59)),
      'This Quarter' => (
          DateTime(now.year, ((now.month - 1) ~/ 3) * 3 + 1, 1),
          DateTime(now.year, ((now.month - 1) ~/ 3) * 3 + 3, 28, 23, 59, 59)
        ),
      'This Year' => (DateTime(now.year, 1, 1), DateTime(now.year, 12, 31, 23, 59, 59)),
      'All Time' => (DateTime(2020, 1, 1), DateTime(2035, 12, 31, 23, 59, 59)),
      _ => (DateTime(now.year, now.month, 1), DateTime(now.year, now.month + 1, 0, 23, 59, 59)),
    };
  }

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

  Widget _buildAccountLedgerHub(AccountModel acc) {
    final store = ApexScope.of(context).apexStore;
    final (startDate, endDate) = _getDateRange();
    final isWatchlisted = _watchlistAccounts.contains(acc.code);

    // Extract all journal entry lines affecting this account
    final matchingLines = <({JournalEntryModel entry, JournalLineModel line})>[];
    for (final je in store.journalEntries) {
      for (final l in je.lines) {
        if (l.accountCode == acc.code) {
          matchingLines.add((entry: je, line: l));
        }
      }
    }

    matchingLines.sort((a, b) => a.entry.date.compareTo(b.entry.date));

    double openingBal = 0.0;
    final periodLines = <({JournalEntryModel entry, JournalLineModel line})>[];

    for (final item in matchingLines) {
      if (item.entry.date.isBefore(startDate)) {
        if (acc.normalBalance.toLowerCase() == 'debit') {
          openingBal += (item.line.debit - item.line.credit);
        } else {
          openingBal += (item.line.credit - item.line.debit);
        }
      } else if (!item.entry.date.isAfter(endDate)) {
        periodLines.add(item);
      }
    }

    double runningBal = openingBal;
    double periodDebits = 0.0;
    double periodCredits = 0.0;

    final computedRows = periodLines.map((item) {
      periodDebits += item.line.debit;
      periodCredits += item.line.credit;
      if (acc.normalBalance.toLowerCase() == 'debit') {
        runningBal += (item.line.debit - item.line.credit);
      } else {
        runningBal += (item.line.credit - item.line.debit);
      }
      return (
        entry: item.entry,
        line: item.line,
        runningBalance: runningBal,
      );
    }).toList();

    final closingBal = runningBal;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Navigation & Filters Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _selectedAccount = null),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back to Accounts'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    '${acc.code} - ${acc.name}',
                    style: AppTypography.pageHeading.copyWith(fontSize: 22),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: _getCategoryColor(acc.category).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      acc.category,
                      style: AppTypography.metadata.copyWith(
                        color: _getCategoryColor(acc.category),
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: DropdownButton<String>(
                      value: _dateRangePreset,
                      underline: const SizedBox(),
                      items: const [
                        DropdownMenuItem(value: 'This Month', child: Text('Date: This Month')),
                        DropdownMenuItem(value: 'This Quarter', child: Text('Date: This Quarter')),
                        DropdownMenuItem(value: 'This Year', child: Text('Date: This Year')),
                        DropdownMenuItem(value: 'All Time', child: Text('Date: All Time')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _dateRangePreset = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: DropdownButton<String>(
                      value: _reportBasis,
                      underline: const SizedBox(),
                      items: const [
                        DropdownMenuItem(value: 'Accrual', child: Text('Basis: Accrual')),
                        DropdownMenuItem(value: 'Cash', child: Text('Basis: Cash')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _reportBasis = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () => _openEditAccountDialog(acc),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit Account'),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 20),

          // 2. Linear / Stripe Split View (68% Running Ledger Sheet, 32% Control Rail)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 68,
                child: _buildLedgerReportSheet(
                  acc: acc,
                  startDate: startDate,
                  endDate: endDate,
                  openingBal: openingBal,
                  computedRows: computedRows,
                  periodDebits: periodDebits,
                  periodCredits: periodCredits,
                  closingBal: closingBal,
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                flex: 32,
                child: _buildAccountControlRail(
                  acc: acc,
                  closingBal: closingBal,
                  isWatchlisted: isWatchlisted,
                  transactionsCount: matchingLines.length,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLedgerReportSheet({
    required AccountModel acc,
    required DateTime startDate,
    required DateTime endDate,
    required double openingBal,
    required List<({JournalEntryModel entry, JournalLineModel line, double runningBalance})> computedRows,
    required double periodDebits,
    required double periodCredits,
    required double closingBal,
  }) {
    final company = ApexScope.of(context).authService.currentCompany;
    final isDebitNormal = acc.normalBalance.toLowerCase() == 'debit';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(color: Colors.black12, blurRadius: 16, offset: Offset(0, 4)),
        ],
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(company?.name ?? 'Apex Business', style: const TextStyle(fontSize: 14, color: Color(0xFF64748B))),
          const SizedBox(height: 4),
          const Text('Account Transactions', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 4),
          Text('Basis : $_reportBasis', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          const SizedBox(height: 6),
          Text(acc.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 4),
          Text(
            'From ${DateFormat('dd MMM yyyy').format(startDate)} To ${DateFormat('dd MMM yyyy').format(endDate)}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 24),

          // Ledger Table
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFE2E8F0)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              children: [
                // Table Header
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
                    border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(width: 85, child: Text('DATE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      Expanded(flex: 3, child: Text('ACCOUNT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      Expanded(flex: 4, child: Text('TRANSACTION DETAILS', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      SizedBox(width: 70, child: Text('TYPE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      SizedBox(width: 95, child: Text('TRANSACTION #', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      SizedBox(width: 75, child: Text('DEBIT', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      SizedBox(width: 75, child: Text('CREDIT', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      SizedBox(width: 8),
                      SizedBox(width: 95, child: Text('AMOUNT (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                    ],
                  ),
                ),

                // 1. Opening Balance Row
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFAFAFA),
                    border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: 85, child: Text('As On ${DateFormat('dd MMM').format(startDate)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF334155)))),
                      const SizedBox(width: 8),
                      const Expanded(flex: 3, child: Text('Opening Balance', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF334155)))),
                      const SizedBox(width: 8),
                      const Expanded(flex: 4, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 70, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 95, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 75, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 75, child: Text('')),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 95,
                        child: Text(
                          CurrencyFormatter.formatBHD(openingBal, includeSymbol: false),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. Transaction Rows
                if (computedRows.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: const Center(
                      child: Text('No journal transactions recorded for this account in this period.', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                    ),
                  )
                else
                  ...computedRows.map((r) {
                    final ref = r.entry.referenceNumber;
                    final displayType = r.entry.sourceTransaction.isNotEmpty ? r.entry.sourceTransaction : 'Journal';
                    final details = r.line.description.isNotEmpty ? r.line.description : r.entry.description;

                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
                      ),
                      child: Row(
                        children: [
                          SizedBox(width: 85, child: Text(DateFormat('dd MMM yyyy').format(r.entry.date), style: const TextStyle(fontSize: 11, color: Color(0xFF334155)))),
                          const SizedBox(width: 8),
                          Expanded(flex: 3, child: Text(acc.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF334155)))),
                          const SizedBox(width: 8),
                          Expanded(flex: 4, child: Text(details, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF475569)))),
                          const SizedBox(width: 8),
                          SizedBox(width: 70, child: Text(displayType, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)))),
                          const SizedBox(width: 8),
                          // Blue Clickable Deep-Link
                          SizedBox(
                            width: 95,
                            child: InkWell(
                              onTap: () {
                                final store = ApexScope.of(context).apexStore;
                                final upperRef = ref.toUpperCase();
                                if ((upperRef.startsWith('INV-') ||
                                        upperRef.startsWith('REC-') ||
                                        upperRef.startsWith('CN-')) &&
                                    widget.onNavigate != null) {
                                  store.requestOpenInvoice(ref);
                                  widget.onNavigate!('invoicing');
                                } else if ((upperRef.startsWith('EXP-') || upperRef.contains('EXP')) &&
                                    widget.onNavigate != null) {
                                  if (upperRef.startsWith('EXP-')) {
                                    store.requestOpenExpense(ref);
                                  }
                                  widget.onNavigate!('expenses');
                                } else if ((upperRef.startsWith('BILL-') || upperRef.startsWith('PUR-')) &&
                                    widget.onNavigate != null) {
                                  store.requestOpenPurchaseBill(ref);
                                  widget.onNavigate!('purchases');
                                } else if (widget.onNavigate != null) {
                                  if (upperRef.startsWith('JE-')) {
                                    store.requestOpenJournalEntry(ref);
                                  }
                                  widget.onNavigate!('journal_entries');
                                }
                              },
                              child: Text(
                                ref,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF2563EB),
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.underline,
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 75,
                            child: Text(
                              r.line.debit > 0 ? CurrencyFormatter.formatBHD(r.line.debit, includeSymbol: false) : '',
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF0F172A)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 75,
                            child: Text(
                              r.line.credit > 0 ? CurrencyFormatter.formatBHD(r.line.credit, includeSymbol: false) : '',
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF0F172A)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 95,
                            child: Text(
                              '${CurrencyFormatter.formatBHD(r.runningBalance.abs(), includeSymbol: false)} ${r.runningBalance >= 0 ? (isDebitNormal ? "Dr" : "Cr") : (isDebitNormal ? "Cr" : "Dr")}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),

                // 3. Total Debits and Credits Row
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total Debits and Credits (${DateFormat('dd MMM').format(startDate)} - ${DateFormat('dd MMM').format(endDate)})',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                        ),
                      ),
                      SizedBox(
                        width: 75,
                        child: Text(
                          CurrencyFormatter.formatBHD(periodDebits, includeSymbol: false),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 75,
                        child: Text(
                          CurrencyFormatter.formatBHD(periodCredits, includeSymbol: false),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ),
                      const SizedBox(width: 103),
                    ],
                  ),
                ),

                // 4. Closing Balance Row
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(6)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: 85, child: Text('As On ${DateFormat('dd MMM').format(endDate)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)))),
                      const SizedBox(width: 8),
                      const Expanded(flex: 3, child: Text('Closing Balance', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)))),
                      const SizedBox(width: 8),
                      const Expanded(flex: 4, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 70, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 95, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 75, child: Text('')),
                      const SizedBox(width: 8),
                      const SizedBox(width: 75, child: Text('')),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 120,
                        child: Text(
                          '${CurrencyFormatter.formatBHD(closingBal.abs())} ${closingBal >= 0 ? (isDebitNormal ? "Dr" : "Cr") : (isDebitNormal ? "Cr" : "Dr")}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1E40AF)),
                        ),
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

  Widget _buildAccountControlRail({
    required AccountModel acc,
    required double closingBal,
    required bool isWatchlisted,
    required int transactionsCount,
  }) {
    final isDebitNormal = acc.normalBalance.toLowerCase() == 'debit';
    final signLabel = closingBal >= 0 ? (isDebitNormal ? 'Dr' : 'Cr') : (isDebitNormal ? 'Cr' : 'Dr');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Closing Balance Card
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('CLOSING BALANCE', style: AppTypography.metadata.copyWith(letterSpacing: 1.2, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    CurrencyFormatter.formatBHD(closingBal.abs()),
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Color(0xFF2563EB)),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '($signLabel)',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Description : An account which tracks the financial balance of ${acc.name.toLowerCase()} in compliance with Bahrain commercial accounting rules.',
                style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Color(0xFF475569), height: 1.4),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 2. Watchlist Toggle Card (Zoho Books Style)
        AppCard(
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Add to the watchlist on my dashboard', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            value: isWatchlisted,
            activeColor: AppColors.primaryAccent,
            onChanged: (val) {
              setState(() {
                if (val == true) {
                  _watchlistAccounts.add(acc.code);
                } else {
                  _watchlistAccounts.remove(acc.code);
                }
              });
            },
          ),
        ),

        const SizedBox(height: 16),

        // 3. Quick Actions Card
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Account Actions', style: AppTypography.cardHeading),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _openEditAccountDialog(acc),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit Account Details'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(40)),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  if (widget.onNavigate != null) widget.onNavigate!('journal_entries');
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('+ Manual Journal Entry'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(40)),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 4. Account Parameters & Security Attributes
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Account Specifications', style: AppTypography.cardHeading),
              const SizedBox(height: 10),
              _buildCoaSpecRow('Account Code', acc.code),
              _buildCoaSpecRow('Category', acc.category),
              _buildCoaSpecRow('Normal Balance', acc.normalBalance),
              _buildCoaSpecRow('Core Control', acc.isSystem ? 'System Protected' : 'Custom Ledger'),
              _buildCoaSpecRow('Status', acc.isActive ? 'Active' : 'Inactive'),
              _buildCoaSpecRow('Total Journal Lines', transactionsCount.toString()),
              const Divider(height: 16, color: AppColors.borderSubtle),
              const Text(
                'Audit logging enforced: all mutations attributed to request.tenantContext.userId under STRIDE.',
                style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCoaSpecRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          Text(value, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    return ListenableBuilder(
      listenable: Listenable.merge([store, dataRefreshNotifier]),
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    if (_selectedAccount != null) {
      return _buildAccountLedgerHub(_selectedAccount!);
    }

    final store = ApexScope.of(context).apexStore;
    final auth = ApexScope.of(context).authService;
    final canManage = auth.hasPermission('accounting.accounts.manage');

    final filteredAccounts = store.chartOfAccounts.where((a) {
      final matchesSmart = switch (_currentSmartView) {
        'Active Accounts' => a.isActive,
        'Inactive Accounts' => !a.isActive,
        'Asset Accounts' => a.category.toLowerCase() == 'asset',
        'Liability Accounts' => a.category.toLowerCase() == 'liability',
        'Equity Accounts' => a.category.toLowerCase() == 'equity',
        'Income Accounts' => a.category.toLowerCase() == 'revenue',
        'Expense Accounts' => a.category.toLowerCase() == 'expense',
        _ => true,
      };
      final matchesCat = _selectedCategory == 'All' ||
          a.category.toLowerCase() == _selectedCategory.toLowerCase();
      final matchesSearch = a.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          a.code.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesDate = matchesDateRange(a.createdAt, _accountDateRange);
      return matchesSmart && matchesCat && matchesSearch && matchesDate;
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
                  Listener(
                    onPointerSignal: (pointerSignal) {
                      if (pointerSignal is PointerScrollEvent) {
                        const views = [
                          'All Accounts',
                          'Active Accounts',
                          'Inactive Accounts',
                          'Asset Accounts',
                          'Liability Accounts',
                          'Equity Accounts',
                          'Income Accounts',
                          'Expense Accounts',
                        ];
                        final currIdx = views.indexOf(_currentSmartView);
                        if (pointerSignal.scrollDelta.dy > 0) {
                          setState(() => _currentSmartView = views[(currIdx + 1) % views.length]);
                        } else if (pointerSignal.scrollDelta.dy < 0) {
                          setState(() => _currentSmartView = views[(currIdx - 1 + views.length) % views.length]);
                        }
                      }
                    },
                    child: PopupMenuButton<String>(
                      initialValue: _currentSmartView,
                      tooltip: 'Scroll mouse wheel or click to switch view',
                      onSelected: (v) => setState(() => _currentSmartView = v),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_currentSmartView, style: AppTypography.pageHeading),
                          const SizedBox(width: 6),
                          const Icon(Icons.keyboard_arrow_down, size: 24, color: AppColors.primaryAccent),
                        ],
                      ),
                      itemBuilder: (ctx) => [
                        for (final v in [
                          'All Accounts',
                          'Active Accounts',
                          'Inactive Accounts',
                          'Asset Accounts',
                          'Liability Accounts',
                          'Equity Accounts',
                          'Income Accounts',
                          'Expense Accounts',
                        ])
                          PopupMenuItem(value: v, child: Text(v, style: AppTypography.bodyMedium)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('Official general ledger accounts hierarchy, normal balances, and live PostgreSQL totals.', style: AppTypography.bodySecondary),
                ],
              ),
              Wrap(
                spacing: 10,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('Hierarchy'), icon: Icon(Icons.account_tree_outlined, size: 15)),
                      ButtonSegment(value: false, label: Text('Flat List'), icon: Icon(Icons.table_rows_outlined, size: 15)),
                    ],
                    selected: {_showHierarchyTree},
                    onSelectionChanged: (sel) => setState(() => _showHierarchyTree = sel.first),
                  ),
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
                DateRangeFilterButton(
                  selectedRange: _accountDateRange,
                  onChanged: (range) => setState(() => _accountDateRange = range),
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

          if (_showHierarchyTree && store.accountHierarchy != null && _searchQuery.trim().isEmpty && _selectedCategory == 'All' && _currentSmartView == 'All Accounts')
            CoaHierarchyView(
              tree: store.accountHierarchy!,
              canManage: canManage,
              onSelectAccount: (acc) => setState(() => _selectedAccount = acc),
              onRefresh: _refresh,
            )
          else
            AppCard(
              padding: EdgeInsets.zero,
            child: filteredAccounts.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Center(
                      child: (store.isLoadingAccounting || _refreshing) && store.chartOfAccounts.isEmpty
                          ? const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(height: 12),
                                Text('Loading Chart of Accounts...'),
                              ],
                            )
                          : Text('No ledger accounts match the current filter.', style: AppTypography.bodySecondary),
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
                                  child: InkWell(
                                    onTap: () => setState(() => _selectedAccount = acc),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Text(
                                      acc.code,
                                      style: AppTypography.bodyMedium.copyWith(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.primaryAccent,
                                        decoration: TextDecoration.underline,
                                      ),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: InkWell(
                                    onTap: () => setState(() => _selectedAccount = acc),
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
                                        Expanded(
                                          child: Text(
                                            acc.name,
                                            style: AppTypography.bodyMedium.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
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
                                      IconButton(
                                        tooltip: 'View Running Ledger',
                                        style: IconButton.styleFrom(
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(30, 30),
                                          padding: EdgeInsets.zero,
                                        ),
                                        icon: const Icon(Icons.menu_book_outlined, size: 17, color: AppColors.primaryAccent),
                                        onPressed: () => setState(() => _selectedAccount = acc),
                                      ),
                                      if (canManage) ...[
                                        IconButton(
                                          tooltip: 'Edit Account',
                                          style: IconButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(30, 30),
                                            padding: EdgeInsets.zero,
                                          ),
                                          icon: const Icon(Icons.edit_outlined, size: 17, color: AppColors.secondaryText),
                                          onPressed: () => _openEditAccountDialog(acc),
                                        ),
                                        IconButton(
                                          tooltip: acc.isSystem ? 'System Account (Protected)' : 'Delete Unused Account',
                                          style: IconButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(30, 30),
                                            padding: EdgeInsets.zero,
                                          ),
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
