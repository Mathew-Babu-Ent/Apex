import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_table_pagination.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../onboarding/month1_onboarding_dialog.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';

/// Expenses Page:
/// Includes Direct Expenses logging and a dedicated Recurring Expenses subpage.
/// Fully supports editable & deletable expenses with 3-day restriction rules and audit logging.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _searchQuery = '';
  DateTimeRange? _dateRange;
  String _selectedCategory = 'All';
  String _selectedSource = 'All';
  int _currentPage = 1;
  int _pageSize = 15;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshData());
  }

  Future<void> _refreshData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      await ApexScope.of(context).apexStore.loadExpenses();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _openRecordExpenseDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _RecordExpenseModal(
        categories: store.expenseCategories,
        onExpenseRecorded: (
          categoryId,
          categoryName,
          description,
          amount,
          paymentSource,
          pickedFile,
        ) async {
          var targetCatId = categoryId;
          if (targetCatId == null || targetCatId.isEmpty) {
            await store.createExpenseCategory(categoryName);
            final matched = store.expenseCategories
                .where((c) => c.name.toLowerCase() == categoryName.toLowerCase())
                .firstOrNull;
            targetCatId = matched?.id ??
                (store.expenseCategories.isNotEmpty ? store.expenseCategories.first.id : null);
          }
          if (targetCatId == null || targetCatId.isEmpty) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Could not resolve expense category.'), backgroundColor: AppColors.danger),
              );
            }
            return;
          }

          final method = paymentSource == 'Cash' ? 'CASH' : 'BANK_TRANSFER';
          final res = await store.createExpense({
            'categoryId': targetCatId,
            'description': description,
            'amount': amount,
            'taxAmount': 0.0,
            'paymentMethod': method,
            'expenseDate': DateTime.now().toUtc().toIso8601String(),
            if (pickedFile != null) ...{
              'receiptFileName': pickedFile.fileName,
              'receiptFileData': pickedFile.dataUri,
            },
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  void _openEditExpenseDialog(ExpenseModel exp) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _EditExpenseModal(
        expense: exp,
        categories: store.expenseCategories,
        onSaved: (categoryId, description, amount, paymentSource, pickedFile) async {
          final method = paymentSource == 'Cash' ? 'CASH' : 'BANK_TRANSFER';
          final res = await store.editExpense(exp.id, {
            if (categoryId != null && categoryId.isNotEmpty) 'categoryId': categoryId,
            'description': description,
            'amount': amount,
            'paymentMethod': method,
            if (pickedFile != null) ...{
              'receiptFileName': pickedFile.fileName,
              'receiptFileData': pickedFile.dataUri,
            },
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
      ),
    );
  }

  void _confirmDeleteExpense(ExpenseModel exp) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense & Reverse Ledger'),
        content: Text(
          'Delete expense "${exp.description}" (${CurrencyFormatter.formatBHD(exp.amount)})? '
          'A compensating reversal journal entry will automatically restore your Cash/Bank and Expense account balances.',
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () async {
              Navigator.pop(ctx);
              final res = await store.deleteExpense(exp.id);
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(res.message),
                  backgroundColor: res.success ? AppColors.success : AppColors.danger,
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            child: const Text('Delete & Reverse'),
          ),
        ],
      ),
    );
  }

  Future<void> _openExpenseReceiptPreview(ExpenseModel exp) async {
    final store = ApexScope.of(context).apexStore;
    try {
      final rec = await store.getExpenseReceipt(exp.id);
      if (!mounted) return;
      final fileName = rec.fileName ?? exp.receiptRef ?? 'expense_receipt';
      final rawData = rec.fileData ?? '';
      Uint8List? bytes;
      String mime = '';
      if (rawData.startsWith('data:')) {
        final idx = rawData.indexOf(',');
        if (idx > 5) {
          mime = rawData.substring(5, idx).split(';').first.toLowerCase();
          bytes = base64Decode(rawData.substring(idx + 1));
        }
      }
      final isImage = bytes != null &&
          (mime.startsWith('image/') ||
              fileName.toLowerCase().endsWith('.png') ||
              fileName.toLowerCase().endsWith('.jpg') ||
              fileName.toLowerCase().endsWith('.jpeg') ||
              fileName.toLowerCase().endsWith('.webp'));
      showDialog(
        context: context,
        builder: (ctx) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: Container(
            width: 500,
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.receipt_long_outlined, color: AppColors.primaryAccent),
                    const SizedBox(width: 8),
                    Expanded(child: Text(fileName, style: AppTypography.sectionHeading, overflow: TextOverflow.ellipsis)),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const SizedBox(height: 12),
                if (isImage)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: Image.memory(bytes!, fit: BoxFit.contain),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        const Icon(Icons.picture_as_pdf_outlined, size: 46, color: AppColors.primaryAccent),
                        const SizedBox(height: 8),
                        Text(fileName, style: AppTypography.bodyMedium),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (bytes != null)
                      OutlinedButton.icon(
                        onPressed: () => PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes!),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Open in Default Viewer'),
                      ),
                    const SizedBox(width: 8),
                    ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
      );
    }
  }

  void _openAddRecurringDialog() {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreateRecurringModal(
        onCreated: (newRec) async {
          if (store.expenseCategories.isEmpty) {
            await store.createExpenseCategory(newRec.category);
          }
          final catId = store.expenseCategories.isNotEmpty ? store.expenseCategories.first.id : '';
          final res = await store.createRecurringExpense({
            'title': newRec.title,
            'categoryId': catId,
            'description': newRec.description.isEmpty ? newRec.title : newRec.description,
            'amount': newRec.amount,
            'taxRate': 0.0,
            'paymentSource': newRec.paymentSource.toUpperCase() == 'CASH' ? 'CASH' : 'BANK',
            'frequency': newRec.frequency.toUpperCase(),
            'nextExpenseDate': newRec.nextExpenseDate.toUtc().toIso8601String(),
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Recurring template "${newRec.title}" scheduled.' : res.message),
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
      builder: (context, _) => _buildView(context),
    );
  }

  Widget _buildView(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final totalExpenses = store.expenses.fold(0.0, (sum, e) => sum + e.amount);
    final bankExpenses = store.expenses.where((e) => e.paymentSource.toLowerCase() == 'bank').fold(0.0, (sum, e) => sum + e.amount);
    final cashExpenses = store.expenses.where((e) => e.paymentSource.toLowerCase() == 'cash').fold(0.0, (sum, e) => sum + e.amount);
    final recurringCommitment = store.recurringExpenses.where((r) => r.status == 'Active').fold(0.0, (sum, r) => sum + r.amount);

    final filteredExpenses = store.expenses.where((e) {
      final matchesSearch = e.description.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          e.expenseCode.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          e.category.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesCategory = _selectedCategory == 'All' || e.category.contains(_selectedCategory);
      final matchesSource = _selectedSource == 'All' || e.paymentSource.toLowerCase() == _selectedSource.toLowerCase();
      final matchesDate = matchesDateRange(e.date, _dateRange);
      return matchesSearch && matchesCategory && matchesSource && matchesDate;
    }).toList();

    final totalRecords = filteredExpenses.length;
    final totalPages = (totalRecords / _pageSize).ceil().clamp(1, 9999);
    final validPage = _currentPage.clamp(1, totalPages);
    final startIndex = (validPage - 1) * _pageSize;
    final pagedExpenses = filteredExpenses.skip(startIndex).take(_pageSize).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 16,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Expenses & Disbursements', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Log operating expenses, allocate between cash & bank ledgers, and manage recurring schedules.', style: AppTypography.bodySecondary),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: _isLoading ? null : _refreshData,
                    icon: _isLoading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 20),
                    tooltip: 'Refresh Expenses',
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => Month1OnboardingDialog.open(context, initialTab: 2),
                    icon: const Icon(Icons.cleaning_services_outlined, size: 17),
                    label: const Text('Import & Clean CSV/XLSX'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _openRecordExpenseDialog,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Record Direct Expense'),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Overview KPI Cards
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Total Operating Expenses',
                  amount: totalExpenses,
                  comparisonPeriod: '${store.expenses.length} posted direct expense vouchers',
                  icon: Icons.payments_outlined,
                  isNegativeAlert: true,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatCard(
                  title: 'Disbursed via Bank',
                  amount: bankExpenses,
                  comparisonPeriod: 'Operating Bank Account',
                  icon: Icons.account_balance,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatCard(
                  title: 'Disbursed via Cash',
                  amount: cashExpenses,
                  comparisonPeriod: 'Cash Register Float',
                  icon: Icons.money_outlined,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatCard(
                  title: 'Monthly Recurring Commitments',
                  amount: recurringCommitment,
                  comparisonPeriod: '${store.recurringExpenses.where((r) => r.status == 'Active').length} active scheduled templates',
                  icon: Icons.repeat,
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Two Tab View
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
                Tab(icon: Icon(Icons.receipt_outlined, size: 18), text: 'Direct Expenses Ledger'),
                Tab(icon: Icon(Icons.event_repeat_outlined, size: 18), text: 'Recurring Expenses Schedule'),
              ],
            ),
          ),

          const SizedBox(height: 20),

          SizedBox(
            height: 640,
            child: TabBarView(
              controller: _tabController,
              children: [
                // SUBPAGE 1: Direct Expenses
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppCard(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              onChanged: (val) => setState(() => _searchQuery = val),
                              decoration: const InputDecoration(
                                hintText: 'Search code, description, or ledger category...',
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
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _selectedCategory,
                                style: AppTypography.bodyMedium,
                                items: [
                                  const DropdownMenuItem(value: 'All', child: Text('All Categories')),
                                  ...store.expenseCategories.map(
                                    (c) => DropdownMenuItem(value: c.name, child: Text(c.name)),
                                  ),
                                  if (!store.expenseCategories.any((c) => c.name.toLowerCase() == 'other'))
                                    const DropdownMenuItem(value: 'Other', child: Text('Other')),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => _selectedCategory = val);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _selectedSource,
                                style: AppTypography.bodyMedium,
                                items: const [
                                  DropdownMenuItem(value: 'All', child: Text('All Sources')),
                                  DropdownMenuItem(value: 'Bank', child: Text('Bank')),
                                  DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => _selectedSource = val);
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Expenses Table
                    Expanded(
                      child: AppCard(
                        padding: EdgeInsets.zero,
                        expandChild: true,
                        child: filteredExpenses.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(40),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.payments_outlined, size: 48, color: AppColors.mutedText.withValues(alpha: 0.5)),
                                      const SizedBox(height: 12),
                                      Text(
                                        _searchQuery.isNotEmpty || _selectedCategory != 'All' || _selectedSource != 'All'
                                            ? 'No expenses match your search or filter criteria'
                                            : 'No direct expenses recorded yet',
                                        style: AppTypography.cardHeading,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        _searchQuery.isNotEmpty || _selectedCategory != 'All' || _selectedSource != 'All'
                                            ? 'Try clearing the search query or changing filters above.'
                                            : 'Click "Record Direct Expense" above to log your first business expenditure.',
                                        style: AppTypography.bodySecondary,
                                        textAlign: TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: LayoutBuilder(
                                      builder: (context, constraints) {
                                        return SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: ConstrainedBox(
                                            constraints: BoxConstraints(minWidth: math.max(920.0, constraints.maxWidth)),
                                            child: SingleChildScrollView(
                                              child: Table(
                                        columnWidths: const {
                                          0: FlexColumnWidth(1.6),
                                          1: FlexColumnWidth(1.3),
                                          2: FlexColumnWidth(2.6),
                                          3: FlexColumnWidth(3.0),
                                          4: FlexColumnWidth(1.4),
                                          5: FlexColumnWidth(1.6),
                                          6: FlexColumnWidth(1.6),
                                          7: FlexColumnWidth(1.0),
                                          8: FlexColumnWidth(1.4),
                                        },
                                        children: [
                                          TableRow(
                                            decoration: const BoxDecoration(
                                              color: AppColors.tableHeaderBackground,
                                              border: Border(bottom: BorderSide(color: AppColors.border)),
                                            ),
                                            children: [
                                              Padding(padding: const EdgeInsets.all(12), child: Text('EXPENSE CODE', style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('DATE', style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('CATEGORY', style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('DESCRIPTION', style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('SOURCE', style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('AMOUNT (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('LOGGED BY', style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('RECEIPT', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                              Padding(padding: const EdgeInsets.all(12), child: Text('ACTIONS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                            ],
                                          ),
                                          ...pagedExpenses.map((exp) {
                                            return TableRow(
                                              decoration: const BoxDecoration(
                                                border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                                              ),
                                              children: [
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Text(exp.expenseCode, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent)),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Text('${exp.date.year}-${exp.date.month.toString().padLeft(2, '0')}-${exp.date.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Text(exp.category, style: AppTypography.bodyMedium.copyWith(fontSize: 12.5)),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Text(exp.description, style: AppTypography.body),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: exp.paymentSource.toLowerCase() == 'cash' ? Colors.amber.withValues(alpha: 0.12) : AppColors.primaryAccentLight,
                                                      borderRadius: BorderRadius.circular(4),
                                                    ),
                                                    child: Text(
                                                      exp.paymentSource,
                                                      style: AppTypography.metadata.copyWith(
                                                        color: exp.paymentSource.toLowerCase() == 'cash' ? Colors.amber.shade900 : AppColors.primaryAccent,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Text(CurrencyFormatter.formatBHD(exp.amount), textAlign: TextAlign.right, style: AppTypography.financialTableAmount),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(12),
                                                  child: Text(exp.loggedBy, style: AppTypography.metadata),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(6),
                                                  child: exp.hasReceipt || exp.receiptRef != null
                                                      ? Center(
                                                          child: IconButton(
                                                            tooltip: exp.receiptRef ?? 'View Receipt Attachment',
                                                            onPressed: () => _openExpenseReceiptPreview(exp),
                                                            icon: const Icon(Icons.receipt_long_outlined, size: 18, color: AppColors.primaryAccent),
                                                          ),
                                                        )
                                                      : Center(child: Text('—', style: AppTypography.metadata.copyWith(color: AppColors.mutedText))),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.all(6),
                                                  child: Wrap(
                                                    alignment: WrapAlignment.center,
                                                    spacing: 2,
                                                    runSpacing: 2,
                                                    children: [
                                                      IconButton(
                                                        icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.secondaryText),
                                                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                        padding: EdgeInsets.zero,
                                                        tooltip: 'Edit Expense',
                                                        onPressed: () => _openEditExpenseDialog(exp),
                                                      ),
                                                      IconButton(
                                                        icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                                                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                        padding: EdgeInsets.zero,
                                                        tooltip: 'Delete Expense',
                                                        onPressed: () => _confirmDeleteExpense(exp),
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
                                        );
                                      },
                                    ),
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
                    ),
                  ],
                ),

                // SUBPAGE 2: Recurring Expenses Schedule
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Scheduled Auto-Recurring Expenses', style: AppTypography.sectionHeading),
                        ElevatedButton.icon(
                          onPressed: _openAddRecurringDialog,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Recurring Expense'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Expanded(
                      child: AppCard(
                        padding: EdgeInsets.zero,
                        child: store.recurringExpenses.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(40),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.repeat, size: 48, color: AppColors.mutedText.withValues(alpha: 0.5)),
                                      const SizedBox(height: 12),
                                      Text('No recurring expenses scheduled yet', style: AppTypography.cardHeading),
                                      const SizedBox(height: 8),
                                      Text(
                                        'Click "Add Recurring Expense" above to schedule automated periodic outlays.',
                                        style: AppTypography.bodySecondary,
                                        textAlign: TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minWidth: math.max(880.0, constraints.maxWidth)),
                              child: Table(
                              columnWidths: const {
                                0: FlexColumnWidth(2.5),
                                1: FlexColumnWidth(2.5),
                                2: FlexColumnWidth(1.8),
                                3: FlexColumnWidth(1.6),
                                4: FlexColumnWidth(1.6),
                                5: FlexColumnWidth(1.6),
                                6: FlexColumnWidth(1.6),
                                7: FlexColumnWidth(1.2),
                              },
                              children: [
                                TableRow(
                                  decoration: const BoxDecoration(
                                    color: AppColors.tableHeaderBackground,
                                    border: Border(bottom: BorderSide(color: AppColors.border)),
                                  ),
                                  children: [
                                    Padding(padding: const EdgeInsets.all(12), child: Text('RECURRING TITLE', style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('CATEGORY', style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('AMOUNT (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('FREQUENCY', style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('PAYMENT SOURCE', style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('LAST EXPENSE DATE', style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('NEXT EXPENSE DATE', style: AppTypography.tableHeader)),
                                    Padding(padding: const EdgeInsets.all(12), child: Text('STATUS', textAlign: TextAlign.center, style: AppTypography.tableHeader)),
                                  ],
                                ),
                                ...store.recurringExpenses.map((rec) {
                                  final isDue = rec.nextExpenseDate.isBefore(DateTime.now().add(const Duration(days: 1)));
                                  return TableRow(
                                    decoration: const BoxDecoration(
                                      border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                                    ),
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(rec.title, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                                            Text(rec.description, style: AppTypography.metadata),
                                          ],
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(rec.category, style: AppTypography.metadata),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(CurrencyFormatter.formatBHD(rec.amount), textAlign: TextAlign.right, style: AppTypography.financialTableAmount),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(rec.frequency, style: AppTypography.bodyMedium),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(rec.paymentSource, style: AppTypography.metadata),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text('${rec.lastExpenseDate.year}-${rec.lastExpenseDate.month.toString().padLeft(2, '0')}-${rec.lastExpenseDate.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Row(
                                          children: [
                                            Text('${rec.nextExpenseDate.year}-${rec.nextExpenseDate.month.toString().padLeft(2, '0')}-${rec.nextExpenseDate.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                                            if (isDue) ...[
                                              const SizedBox(width: 6),
                                              const StatusBadge(label: 'Due Now', variant: BadgeVariant.danger),
                                            ],
                                          ],
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Center(
                                          child: StatusBadge(
                                            label: rec.status,
                                            variant: rec.status == 'Active' ? BadgeVariant.success : BadgeVariant.neutral,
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
                    ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordExpenseModal extends StatefulWidget {
  final List<ExpenseCategoryModel> categories;
  final Future<void> Function(
    String? categoryId,
    String categoryName,
    String description,
    double amount,
    String paymentSource,
    PickedAttachmentFile? pickedFile,
  ) onExpenseRecorded;

  const _RecordExpenseModal({
    required this.categories,
    required this.onExpenseRecorded,
  });

  @override
  State<_RecordExpenseModal> createState() => _RecordExpenseModalState();
}

class _RecordExpenseModalState extends State<_RecordExpenseModal> {
  final _descCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();

  String? _selectedCategoryId;
  String _category = 'Rent & Lease';
  String _paymentSource = 'Bank';
  PickedAttachmentFile? _pickedFile;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    if (widget.categories.isNotEmpty) {
      _selectedCategoryId = widget.categories.first.id;
      _category = widget.categories.first.name;
    } else {
      _category = 'Other';
    }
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
                const Row(
                  children: [
                    Icon(Icons.payments_outlined, color: AppColors.primaryAccent),
                    SizedBox(width: 8),
                    Text('Record Operating Expense', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),

            DropdownButtonFormField<String>(
              value: _selectedCategoryId ?? _category,
              decoration: const InputDecoration(
                labelText: 'Expense Category *',
                helperText: 'Posts directly to linked Operating Expense Account.',
              ),
              items: widget.categories.isNotEmpty
                  ? widget.categories
                      .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name)))
                      .toList()
                  : const [
                      DropdownMenuItem(value: 'Rent & Lease', child: Text('Rent & Lease')),
                      DropdownMenuItem(value: 'Salaries & Wages', child: Text('Salaries & Wages')),
                      DropdownMenuItem(value: 'Electricity & Water (EWA)', child: Text('Electricity & Water (EWA)')),
                      DropdownMenuItem(value: 'Internet & Telecom', child: Text('Internet & Telecom')),
                      DropdownMenuItem(value: 'Marketing & Advertising', child: Text('Marketing & Advertising')),
                      DropdownMenuItem(value: 'Office Supplies', child: Text('Office Supplies')),
                      DropdownMenuItem(value: 'Other', child: Text('Other')),
                    ],
              onChanged: (val) {
                if (val == null) return;
                setState(() {
                  if (widget.categories.isNotEmpty) {
                    _selectedCategoryId = val;
                    _category = widget.categories.firstWhere((c) => c.id == val).name;
                  } else {
                    _selectedCategoryId = null;
                    _category = val;
                  }
                });
              },
            ),

            const SizedBox(height: 14),

            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(
                labelText: 'Expense Description *',
                hintText: 'e.g. October high-speed fiber internet bill',
              ),
            ),

            const SizedBox(height: 14),

            TextField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
              decoration: const InputDecoration(
                labelText: 'Amount (BHD) *',
                hintText: '0.000',
                suffixText: 'BHD',
              ),
            ),

            const SizedBox(height: 14),

            Text('Disbursed From Account *', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => setState(() => _paymentSource = 'Bank'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _paymentSource == 'Bank' ? AppColors.primaryAccentLight : AppColors.surface,
                      side: BorderSide(color: _paymentSource == 'Bank' ? AppColors.primaryAccent : AppColors.border),
                    ),
                    icon: Icon(Icons.account_balance, size: 16, color: _paymentSource == 'Bank' ? AppColors.primaryAccent : AppColors.secondaryText),
                    label: Text('Bank Transfer / BenefitPay', style: TextStyle(color: _paymentSource == 'Bank' ? AppColors.primaryAccent : AppColors.primaryText)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => setState(() => _paymentSource = 'Cash'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _paymentSource == 'Cash' ? Colors.amber.withValues(alpha: 0.15) : AppColors.surface,
                      side: BorderSide(color: _paymentSource == 'Cash' ? Colors.amber.shade800 : AppColors.border),
                    ),
                    icon: Icon(Icons.payments, size: 16, color: _paymentSource == 'Cash' ? Colors.amber.shade800 : AppColors.secondaryText),
                    label: Text('Cash Drawer', style: TextStyle(color: _paymentSource == 'Cash' ? Colors.amber.shade900 : AppColors.primaryText)),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // OS File Explorer Receipt Picker
            Text('Receipt / Bill Image or PDF (Optional)', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        final res = await PlatformHelper.pickAttachmentFile();
                        if (res != null && mounted) {
                          setState(() => _pickedFile = res);
                        }
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(e.toString().replaceFirst('FormatException: ', '')),
                            backgroundColor: AppColors.danger,
                          ),
                        );
                      }
                    },
                    icon: Icon(
                      _pickedFile != null ? Icons.check_circle_outline : Icons.upload_file_outlined,
                      size: 16,
                      color: _pickedFile != null ? AppColors.success : AppColors.primaryAccent,
                    ),
                    label: Text(
                      _pickedFile != null
                          ? '${_pickedFile!.fileName} (${(_pickedFile!.byteLength / 1024).toStringAsFixed(0)} KB)'
                          : 'Browse Receipt Photo / PDF in File Explorer',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (_pickedFile != null) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Remove attachment',
                    onPressed: () => setState(() => _pickedFile = null),
                    icon: const Icon(Icons.close, size: 18, color: AppColors.danger),
                  ),
                ],
              ],
            ),

            const SizedBox(height: 24),

            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(_amountCtrl.text) ?? 0.0;
                          final desc = _descCtrl.text.trim();
                          if (amt <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please enter a valid expense amount greater than 0.000 BHD.'), backgroundColor: AppColors.danger),
                            );
                            return;
                          }
                          if (desc.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please enter an expense description.'), backgroundColor: AppColors.danger),
                            );
                            return;
                          }

                          setState(() => _isSubmitting = true);
                          await widget.onExpenseRecorded(
                            _selectedCategoryId,
                            _category,
                            desc,
                            amt,
                            _paymentSource,
                            _pickedFile,
                          );
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: Text(_isSubmitting ? 'Posting...' : 'Post Operating Expense'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditExpenseModal extends StatefulWidget {
  final ExpenseModel expense;
  final List<ExpenseCategoryModel> categories;
  final Future<void> Function(
    String? categoryId,
    String description,
    double amount,
    String paymentSource,
    PickedAttachmentFile? pickedFile,
  ) onSaved;

  const _EditExpenseModal({
    required this.expense,
    required this.categories,
    required this.onSaved,
  });

  @override
  State<_EditExpenseModal> createState() => _EditExpenseModalState();
}

class _EditExpenseModalState extends State<_EditExpenseModal> {
  late TextEditingController _descCtrl;
  late TextEditingController _amountCtrl;
  String? _selectedCategoryId;
  late String _paymentSource;
  PickedAttachmentFile? _pickedFile;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _descCtrl = TextEditingController(text: widget.expense.description);
    _amountCtrl = TextEditingController(text: widget.expense.amount.toStringAsFixed(3));
    _selectedCategoryId = widget.expense.categoryId ??
        widget.categories.where((c) => c.name == widget.expense.category).firstOrNull?.id;
    _paymentSource = widget.expense.paymentSource == 'Cash' ? 'Cash' : 'Bank';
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
                Text('Edit Expense: ${widget.expense.expenseCode}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _isSaving ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            if (widget.categories.isNotEmpty) ...[
              DropdownButtonFormField<String>(
                value: widget.categories.any((c) => c.id == _selectedCategoryId)
                    ? _selectedCategoryId
                    : widget.categories.first.id,
                decoration: const InputDecoration(labelText: 'Category *'),
                items: widget.categories
                    .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name)))
                    .toList(),
                onChanged: (val) => setState(() => _selectedCategoryId = val),
              ),
              const SizedBox(height: 12),
            ],
            TextField(controller: _descCtrl, decoration: const InputDecoration(labelText: 'Description *')),
            const SizedBox(height: 12),
            TextField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
              decoration: const InputDecoration(labelText: 'Amount (BHD) *', suffixText: 'BHD'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _paymentSource,
              decoration: const InputDecoration(labelText: 'Source'),
              items: const [
                DropdownMenuItem(value: 'Bank', child: Text('Bank Transfer / BenefitPay')),
                DropdownMenuItem(value: 'Cash', child: Text('Cash Drawer')),
              ],
              onChanged: (val) => setState(() => _paymentSource = val ?? _paymentSource),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await PlatformHelper.pickAttachmentFile();
                if (picked != null && mounted) {
                  setState(() => _pickedFile = picked);
                }
              },
              icon: const Icon(Icons.upload_file_outlined, size: 16),
              label: Text(
                _pickedFile != null
                    ? 'New Attachment: ${_pickedFile!.fileName}'
                    : (widget.expense.receiptRef != null
                        ? 'Replace Receipt (${widget.expense.receiptRef})'
                        : 'Attach Receipt Image / PDF'),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: _isSaving ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _isSaving
                      ? null
                      : () async {
                          final amt = double.tryParse(_amountCtrl.text) ?? widget.expense.amount;
                          final desc = _descCtrl.text.trim();
                          if (amt <= 0 || desc.isEmpty) return;
                          setState(() => _isSaving = true);
                          await widget.onSaved(
                            _selectedCategoryId,
                            desc,
                            amt,
                            _paymentSource,
                            _pickedFile,
                          );
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: Text(_isSaving ? 'Updating...' : 'Save & Sync Ledger'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateRecurringModal extends StatefulWidget {
  final Function(RecurringExpenseModel newRec) onCreated;

  const _CreateRecurringModal({required this.onCreated});

  @override
  State<_CreateRecurringModal> createState() => _CreateRecurringModalState();
}

class _CreateRecurringModalState extends State<_CreateRecurringModal> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _amtCtrl = TextEditingController();
  final _category = 'Commercial Property Rent';
  String _source = 'Bank';
  String _frequency = 'Monthly';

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
              children: const [
                Text('Add Recurring Expense Template', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            const Divider(height: 20, color: AppColors.border),
            TextField(controller: _titleCtrl, decoration: const InputDecoration(labelText: 'Title / Vendor Name *')),
            const SizedBox(height: 10),
            TextField(controller: _descCtrl, decoration: const InputDecoration(labelText: 'Description')),
            const SizedBox(height: 10),
            TextField(
              controller: _amtCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
              decoration: const InputDecoration(labelText: 'Amount (BHD) *', suffixText: 'BHD'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _source,
                    decoration: const InputDecoration(labelText: 'Source'),
                    items: const [
                      DropdownMenuItem(value: 'Bank', child: Text('Bank')),
                      DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    ],
                    onChanged: (val) => setState(() => _source = val ?? _source),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _frequency,
                    decoration: const InputDecoration(labelText: 'Frequency'),
                    items: const [
                      DropdownMenuItem(value: 'Weekly', child: Text('Weekly')),
                      DropdownMenuItem(value: 'Monthly', child: Text('Monthly')),
                      DropdownMenuItem(value: 'Quarterly', child: Text('Quarterly')),
                    ],
                    onChanged: (val) => setState(() => _frequency = val ?? _frequency),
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
                  onPressed: () {
                    final amt = double.tryParse(_amtCtrl.text) ?? 0.0;
                    if (_titleCtrl.text.trim().isEmpty || amt <= 0) return;

                    final rec = RecurringExpenseModel(
                      id: 'rec_${DateTime.now().millisecondsSinceEpoch}',
                      title: _titleCtrl.text.trim(),
                      category: _category,
                      description: _descCtrl.text.trim(),
                      amount: amt,
                      paymentSource: _source,
                      frequency: _frequency,
                      lastExpenseDate: DateTime.now().subtract(const Duration(days: 30)),
                      nextExpenseDate: DateTime.now().add(const Duration(days: 1)),
                      status: 'Active',
                    );
                    widget.onCreated(rec);
                    Navigator.pop(context);
                  },
                  child: const Text('Schedule Recurring'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
