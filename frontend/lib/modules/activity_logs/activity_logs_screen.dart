import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/widgets/app_table_pagination.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/status_badge.dart';

/// Activity Logs & Audit History Screen adhering to Section 17 of the Blueprint.
/// Append-only audit records for all security, operational, and financial transactions.
/// Features multi-criteria filtering: Timeframe, Member, Action, Category, and Result.
class ActivityLogsScreen extends StatefulWidget {
  const ActivityLogsScreen({super.key});

  @override
  State<ActivityLogsScreen> createState() => _ActivityLogsScreenState();
}

class _ActivityLogsScreenState extends State<ActivityLogsScreen> {
  String _selectedTimeframe = 'All Time';
  String _selectedMember = 'All Members';
  String _selectedAction = 'All Actions';
  String _selectedCategory = 'All';
  String _selectedResult = 'All Results';
  String _searchQuery = '';
  DateTimeRange? _dateRange;
  int _logPage = 1;
  int _logPageSize = 20;

  final List<String> _timeframes = ['All Time', 'Today', 'Yesterday', 'Last 7 Days', 'Last 30 Days'];

  String _formatActionName(String rawAction) {
    if (rawAction == 'All Actions') return rawAction;
    final upper = rawAction.toUpperCase();
    if (upper.contains('TRANSACTION_ENGINE_SALES_CASH') || upper == 'SALE_CASH') return 'POS Cash Sale';
    if (upper.contains('TRANSACTION_ENGINE_SALES_BENEFIT') || upper == 'SALE_CARD') return 'POS BenefitPay Sale';
    if (upper.contains('TRANSACTION_ENGINE_SALES_SPLIT') || upper == 'SALE_SPLIT') return 'POS Split Sale';
    if (upper == 'STOCK_MOVEMENT_DELETED') return 'Stock Movement Deleted & Reversed';
    if (upper == 'STOCK_MOVEMENT_UPDATED') return 'Stock Movement Edited';
    if (upper.contains('STOCK_INTAKE') || upper.contains('PURCHASE_RECEIPT')) return 'Stock Intake Recorded';
    if (upper.contains('STOCK_ADJUSTMENT')) return 'Stock Adjustment Logged';
    if (upper.contains('STOCK_DAMAGE')) return 'Damage / Waste Logged';
    if (upper.contains('PRODUCT_CREATE')) return 'Product Created';
    if (upper.contains('PRODUCT_UPDATE')) return 'Product Updated / Archived';
    if (upper.contains('INVOICE_REVERT')) return 'Paid Invoice Reverted';
    if (upper.contains('INVOICE_CANCEL')) return 'Invoice Cancelled';
    if (upper.contains('INVOICE_EDIT') || upper.contains('INVOICE_UPDATE')) return 'Invoice Edited';
    if (upper.contains('INVOICE_CREATE')) return 'Tax Invoice Created';
    if (upper.contains('INVOICE_PAYMENT') || upper.contains('INVOICE_STATUS')) return 'Invoice Payment Collected';
    if (upper.contains('BILL_CREATE') || upper.contains('PURCHASE_CREATE')) return 'Purchase Bill Recorded';
    if (upper.contains('BILL_PAYMENT')) return 'Purchase Bill Paid';
    if (upper.contains('EXPENSE_CREATE')) return 'Operating Expense Recorded';
    if (upper.contains('AUTH_LOGIN_FAILED')) return 'Failed Sign-In Attempt';
    if (upper.contains('AUTH_LOGIN') || upper == 'LOGIN') return 'User Signed In';
    if (upper.contains('AUTH_LOGOUT') || upper == 'LOGOUT') return 'User Signed Out';
    if (upper.contains('MFA')) return 'MFA Security Event';
    if (upper.contains('COMPANY_SETTINGS')) return 'Company Settings Updated';
    if (upper.contains('MEMBER_INVITE')) return 'Member Invited';
    if (upper.contains('OWNERSHIP_TRANSFER')) return 'Ownership Transferred';
    if (upper.contains('ROLE_CREATE')) return 'Custom Role Created';
    if (upper.contains('ROLE_UPDATE')) return 'Role Permissions Updated';
    if (upper.contains('CUSTOMER_CREATE')) return 'Customer Account Registered';
    if (upper.contains('SUPPLIER_CREATE')) return 'Supplier Registered';
    if (upper.contains('JOURNAL_MANUAL')) return 'Manual Journal Posted';
    if (upper.contains('JOURNAL_REVERS')) return 'Journal Entry Reversed';
    if (upper.contains('JOURNAL_EDIT') || upper.contains('JOURNAL_UPDATE')) return 'Journal Entry Edited';

    return rawAction
        .replaceAll('_', ' ')
        .split(' ')
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(' ');
  }

  void _openLogDetailDialog(ActivityLogModel log) {
    final fullTime = DateFormat('yyyy-MM-dd HH:mm:ss').format(log.timestamp);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.history_outlined, color: AppColors.primaryAccent, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(_formatActionName(log.action), style: AppTypography.cardHeading)),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _detailRow('When', fullTime),
                _detailRow('Member', log.memberName),
                _detailRow('Category', log.category),
                _detailRow('Summary', log.relatedRecord),
                _detailRow('Result', log.result),
                if (log.previousState != null && log.previousState!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text('BEFORE', style: AppTypography.tableHeader),
                  const SizedBox(height: 6),
                  _stateBox(log.previousState!),
                ],
                if (log.newState != null && log.newState!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text('AFTER', style: AppTypography.tableHeader),
                  const SizedBox(height: 6),
                  _stateBox(log.newState!),
                ],
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 90, child: Text(label, style: AppTypography.metadata)),
          Expanded(child: Text(value, style: AppTypography.bodyMedium)),
        ],
      ),
    );
  }

  Widget _stateBox(Map<String, dynamic> state) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: state.entries
            .map((e) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 140,
                        child: Text(e.key, style: AppTypography.metadata.copyWith(fontFamily: 'monospace')),
                      ),
                      Expanded(
                        child: Text(
                          '${e.value}',
                          style: AppTypography.bodySecondary.copyWith(color: AppColors.primaryText),
                        ),
                      ),
                    ],
                  ),
                ))
            .toList(),
      ),
    );
  }

  Future<void> _exportAuditTrailCsv(List<ActivityLogModel> logs) async {
    try {
      final buffer = StringBuffer();
      buffer.write('\uFEFF');
      buffer.writeln('Timestamp,Member,Action Performed,Category,Related Record,Result');
      for (final log in logs) {
        final time = DateFormat('yyyy-MM-dd HH:mm:ss').format(log.timestamp);
        final member = '"${log.memberName.replaceAll('"', '""')}"';
        final action = '"${_formatActionName(log.action).replaceAll('"', '""')}"';
        final cat = '"${log.category.replaceAll('"', '""')}"';
        final rec = '"${log.relatedRecord.replaceAll('"', '""')}"';
        final res = '"${log.result.replaceAll('"', '""')}"';
        buffer.writeln('$time,$member,$action,$cat,$rec,$res');
      }

      final defaultDir = await PlatformHelper.getDefaultReceiptsFolder();
      final filename = 'Apex_Audit_Trail_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.csv';
      final bytes = utf8.encode(buffer.toString());
      final savedPath = await PlatformHelper.saveFileToDirectory(defaultDir, filename, bytes);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Audit trail exported successfully to $savedPath'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to export audit trail: $e'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
  final List<String> _categories = ['All', 'Sales', 'Accounting', 'Inventory', 'Administration'];
  final List<String> _results = ['All Results', 'Success', 'Failed'];

  void _resetFilters() {
    setState(() {
      _selectedTimeframe = 'All Time';
      _selectedMember = 'All Members';
      _selectedAction = 'All Actions';
      _selectedCategory = 'All';
      _selectedResult = 'All Results';
      _searchQuery = '';
      _logPage = 1;
    });
  }

  bool _matchesTimeframe(DateTime timestamp) {
    final now = DateTime.now();
    switch (_selectedTimeframe) {
      case 'Today':
        return timestamp.year == now.year && timestamp.month == now.month && timestamp.day == now.day;
      case 'Yesterday':
        final yesterday = now.subtract(const Duration(days: 1));
        return timestamp.year == yesterday.year && timestamp.month == yesterday.month && timestamp.day == yesterday.day;
      case 'Last 7 Days':
        return now.difference(timestamp).inDays <= 7;
      case 'Last 30 Days':
        return now.difference(timestamp).inDays <= 30;
      case 'All Time':
      default:
        return true;
    }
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
    final memberSet = {'All Members', ...store.activityLogs.map((l) => l.memberName), ...store.members.map((m) => m.name)};
    final actionSet = {'All Actions', ...store.activityLogs.map((l) => l.action)};

    final filteredLogs = store.activityLogs.where((log) {
      // Timeframe & custom date range check
      if (!_matchesTimeframe(log.timestamp)) return false;
      if (!matchesDateRange(log.timestamp, _dateRange)) return false;

      // Category check
      if (_selectedCategory != 'All' && log.category != _selectedCategory) return false;

      // Member check
      if (_selectedMember != 'All Members' && log.memberName != _selectedMember) return false;

      // Action check
      if (_selectedAction != 'All Actions' && log.action != _selectedAction) return false;

      // Result check
      if (_selectedResult != 'All Results' && log.result != _selectedResult) return false;

      // Search query check
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final match = log.memberName.toLowerCase().contains(q) ||
            log.action.toLowerCase().contains(q) ||
            _formatActionName(log.action).toLowerCase().contains(q) ||
            log.category.toLowerCase().contains(q) ||
            log.relatedRecord.toLowerCase().contains(q);
        if (!match) return false;
      }

      return true;
    }).toList();

    final totalLogs = filteredLogs.length;
    final maxLogPage = math.max(1, (totalLogs / _logPageSize).ceil());
    final effectiveLogPage = _logPage.clamp(1, maxLogPage);
    final logStart = (effectiveLogPage - 1) * _logPageSize;
    final pagedLogs = totalLogs == 0
        ? <ActivityLogModel>[]
        : filteredLogs.skip(logStart).take(_logPageSize).toList();

    final isFiltered = _selectedTimeframe != 'All Time' ||
        _dateRange != null ||
        _selectedMember != 'All Members' ||
        _selectedAction != 'All Actions' ||
        _selectedCategory != 'All' ||
        _selectedResult != 'All Results' ||
        _searchQuery.isNotEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Activity Logs', style: AppTypography.pageHeading),
                    const SizedBox(height: 4),
                    Text('Review actions and changes made within your company (Append-only audit trail).',
                        style: AppTypography.bodySecondary,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                onPressed: () => _exportAuditTrailCsv(filteredLogs),
                icon: const Icon(Icons.download, size: 16),
                label: const Text('Export Audit Trail'),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // Multi-Filter Control Bar
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.filter_list, size: 18, color: AppColors.primaryAccent),
                    const SizedBox(width: 8),
                    Text('Filter Audit Trail', style: AppTypography.cardHeading.copyWith(fontSize: 14)),
                    const Spacer(),
                    if (isFiltered)
                      TextButton.icon(
                        onPressed: _resetFilters,
                        icon: const Icon(Icons.clear_all, size: 16, color: AppColors.danger),
                        label: const Text('Reset All Filters', style: TextStyle(color: AppColors.danger, fontSize: 13)),
                      ),
                  ],
                ),
                const SizedBox(height: 14),

                // Dropdowns Grid
                LayoutBuilder(
                  builder: (context, constraints) {
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        // Timeframe Dropdown
                        SizedBox(
                          width: 170,
                          child: DropdownButtonFormField<String>(
                            initialValue: _selectedTimeframe,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Timeframe',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            items: _timeframes.map((t) => DropdownMenuItem(value: t, child: Text(t, style: AppTypography.body))).toList(),
                            onChanged: (val) {
                              if (val != null) setState(() { _selectedTimeframe = val; _logPage = 1; });
                            },
                          ),
                        ),

                        // Member Dropdown
                        SizedBox(
                          width: 190,
                          child: DropdownButtonFormField<String>(
                            initialValue: _selectedMember,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Member',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            items: memberSet.map((m) => DropdownMenuItem(value: m, child: Text(m, style: AppTypography.body, overflow: TextOverflow.ellipsis))).toList(),
                            onChanged: (val) {
                              if (val != null) setState(() { _selectedMember = val; _logPage = 1; });
                            },
                          ),
                        ),

                        // Action Dropdown
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<String>(
                            initialValue: _selectedAction,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Action Performed',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            items: actionSet
                                .map((a) => DropdownMenuItem(
                                      value: a,
                                      child: Text(_formatActionName(a), style: AppTypography.body, overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) setState(() { _selectedAction = val; _logPage = 1; });
                            },
                          ),
                        ),

                        // Result Dropdown
                        SizedBox(
                          width: 150,
                          child: DropdownButtonFormField<String>(
                            initialValue: _selectedResult,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Result',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            items: _results.map((r) => DropdownMenuItem(value: r, child: Text(r, style: AppTypography.body))).toList(),
                            onChanged: (val) {
                              if (val != null) setState(() { _selectedResult = val; _logPage = 1; });
                            },
                          ),
                        ),

                        // Search Input + Date Range Picker
                        SizedBox(
                          width: 200,
                          child: TextField(
                            onChanged: (val) => setState(() { _searchQuery = val; _logPage = 1; }),
                            decoration: const InputDecoration(
                              labelText: 'Search details...',
                              prefixIcon: Icon(Icons.search, size: 16),
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                          ),
                        ),
                        DateRangeFilterButton(
                          selectedRange: _dateRange,
                          onChanged: (range) => setState(() {
                            _dateRange = range;
                            _logPage = 1;
                          }),
                        ),
                      ],
                    );
                  },
                ),

                const SizedBox(height: 14),

                // Category Filter Pills
                Row(
                  children: [
                    Text('Category: ', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        children: _categories.map((cat) {
                          final isSelected = _selectedCategory == cat;
                          return ChoiceChip(
                            label: Text(cat),
                            selected: isSelected,
                            onSelected: (_) => setState(() => _selectedCategory = cat),
                            backgroundColor: AppColors.surface,
                            selectedColor: AppColors.primaryAccentLight,
                            side: BorderSide(color: isSelected ? AppColors.primaryAccent : AppColors.border),
                            labelStyle: AppTypography.buttonText.copyWith(
                              color: isSelected ? AppColors.primaryAccent : AppColors.secondaryText,
                              fontSize: 12,
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Count Indicator
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Showing ${filteredLogs.length} of ${store.activityLogs.length} audit records',
                  style: AppTypography.metadata.copyWith(color: AppColors.secondaryText),
                ),
                Text(
                  'Audit trail is immutable and cryptographically timestamped.',
                  style: AppTypography.metadata,
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Audit Log Table (Section 17.1)
          AppCard(
            padding: EdgeInsets.zero,
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(1.8),
                1: FlexColumnWidth(1.8),
                2: FlexColumnWidth(2.8),
                3: FlexColumnWidth(1.6),
                4: FlexColumnWidth(2.8),
                5: FlexColumnWidth(1.1),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                  ),
                  children: [
                    Padding(padding: const EdgeInsets.all(12), child: Text('Timestamp', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(12), child: Text('Member', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(12), child: Text('Action Performed', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(12), child: Text('Category', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(12), child: Text('Related Record', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(12), child: Text('Result', style: AppTypography.tableHeader)),
                  ],
                ),
                if (filteredLogs.isEmpty)
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(
                          child: Text('No activity logs match the selected filters.', style: AppTypography.bodySecondary),
                        ),
                      ),
                      const SizedBox(),
                      const SizedBox(),
                      const SizedBox(),
                      const SizedBox(),
                      const SizedBox(),
                    ],
                  )
                else
                  ...pagedLogs.map((log) {
                    final formattedTime =
                        '${log.timestamp.month.toString().padLeft(2, '0')}/${log.timestamp.day.toString().padLeft(2, '0')} ${log.timestamp.hour.toString().padLeft(2, '0')}:${log.timestamp.minute.toString().padLeft(2, '0')}';
                    return TableRow(
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                      ),
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(formattedTime, style: AppTypography.metadata.copyWith(fontFamily: 'monospace'))),
                        Padding(padding: const EdgeInsets.all(12), child: Text(log.memberName, style: AppTypography.bodyMedium)),
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(_formatActionName(log.action), style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w500))),
                        Padding(padding: const EdgeInsets.all(12), child: Text(log.category, style: AppTypography.bodySecondary)),
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: InkWell(
                              onTap: () => _openLogDetailDialog(log),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      log.relatedRecord,
                                      style: AppTypography.bodySecondary.copyWith(color: AppColors.primaryAccent),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.open_in_new, size: 13, color: AppColors.primaryAccent),
                                ],
                              ),
                            )),
                        Padding(padding: const EdgeInsets.all(12), child: StatusBadge.fromStatus(log.result)),
                      ],
                    );
                  }),
              ],
            ),
          ),
          AppTablePagination(
            currentPage: effectiveLogPage,
            totalRecords: totalLogs,
            pageSize: _logPageSize,
            onPageChanged: (p) => setState(() => _logPage = p),
            onPageSizeChanged: (s) => setState(() {
              _logPageSize = s;
              _logPage = 1;
            }),
          ),
        ],
      ),
    );
  }
}
