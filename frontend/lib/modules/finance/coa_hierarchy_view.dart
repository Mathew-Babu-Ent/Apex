import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/status_badge.dart';
import '../management/parties/party_detail_dialog.dart';

/// Expandable Chart of Accounts Tree showing hierarchical `AccountGroup` nodes,
/// mapped GL `AccountModel` rows, and subsidiary `PartyLedgerModel` sub-ledgers
/// with live GL control reconciliation.
class CoaHierarchyView extends StatefulWidget {
  final AccountHierarchyTreeModel tree;
  final bool canManage;
  final void Function(AccountModel account) onSelectAccount;
  final VoidCallback onRefresh;

  const CoaHierarchyView({
    super.key,
    required this.tree,
    required this.canManage,
    required this.onSelectAccount,
    required this.onRefresh,
  });

  @override
  State<CoaHierarchyView> createState() => _CoaHierarchyViewState();
}

class _CoaHierarchyViewState extends State<CoaHierarchyView> {
  final Set<String> _collapsedGroupIds = {};
  final Set<String> _expandedLedgerGroups = {};

  Future<void> _openCreateGroupDialog(BuildContext context, AccountGroupNodeModel parent) async {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final store = ApexScope.of(context).apexStore;
    final messenger = ScaffoldMessenger.of(context);

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New Subgroup under "${parent.name}"'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Group Name *', hintText: 'e.g. Regional Banks'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                decoration: const InputDecoration(labelText: 'Group Code (Optional)', hintText: 'e.g. GRP-1125'),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              final res = await store.createAccountGroup({
                'name': name,
                if (codeCtrl.text.trim().isNotEmpty) 'code': codeCtrl.text.trim(),
                'parentGroupId': parent.id,
              });
              if (res.success) widget.onRefresh();
              messenger.showSnackBar(
                SnackBar(
                  content: Text(res.message),
                  backgroundColor: res.success ? AppColors.success : AppColors.danger,
                ),
              );
            },
            child: const Text('Create Group'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteGroup(BuildContext context, AccountGroupNodeModel group) async {
    final store = ApexScope.of(context).apexStore;
    final messenger = ScaffoldMessenger.of(context);
    final res = await store.deleteAccountGroup(group.id);
    if (res.success) widget.onRefresh();
    messenger.showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
      ),
    );
  }

  Widget _buildGroupNode(BuildContext context, AccountGroupNodeModel group, int depth) {
    final isCollapsed = _collapsedGroupIds.contains(group.id);
    final showLedgers = _expandedLedgerGroups.contains(group.id);
    final store = ApexScope.of(context).apexStore;
    final isRoot = depth == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() {
            if (isCollapsed) {
              _collapsedGroupIds.remove(group.id);
            } else {
              _collapsedGroupIds.add(group.id);
            }
          }),
          child: Container(
            padding: EdgeInsets.fromLTRB(14 + depth * 20.0, isRoot ? 12 : 9, 14, isRoot ? 12 : 9),
            decoration: BoxDecoration(
              color: isRoot ? AppColors.tableHeaderBackground : AppColors.surfaceSubtle.withValues(alpha: 0.55),
              border: const Border(bottom: BorderSide(color: AppColors.borderSubtle)),
            ),
            child: Row(
              children: [
                Icon(
                  isCollapsed ? Icons.chevron_right : Icons.expand_more,
                  size: 18,
                  color: AppColors.secondaryText,
                ),
                const SizedBox(width: 6),
                Icon(
                  isRoot ? Icons.folder_special_outlined : Icons.folder_outlined,
                  size: 17,
                  color: AppColors.primaryAccent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        group.name,
                        style: AppTypography.bodyMedium.copyWith(
                          fontWeight: isRoot ? FontWeight.bold : FontWeight.w600,
                          fontSize: isRoot ? 13.5 : 13,
                        ),
                      ),
                      if ((group.code ?? '').isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          group.code!,
                          style: AppTypography.metadata.copyWith(fontFamily: 'monospace', fontSize: 11),
                        ),
                      ],
                      const SizedBox(width: 8),
                      StatusBadge(
                        label: isRoot ? '${group.rootType} • ${group.reportType}' : 'Group',
                        variant: BadgeVariant.neutral,
                      ),
                    ],
                  ),
                ),
                if (widget.canManage) ...[
                  IconButton(
                    tooltip: 'Add Subgroup',
                    icon: const Icon(Icons.create_new_folder_outlined, size: 16, color: AppColors.primaryAccent),
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    padding: EdgeInsets.zero,
                    onPressed: () => _openCreateGroupDialog(context, group),
                  ),
                  if (!group.isSystem && group.children.isEmpty && group.accounts.isEmpty && group.partyLedgers.isEmpty)
                    IconButton(
                      tooltip: 'Delete Empty Group',
                      icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      padding: EdgeInsets.zero,
                      onPressed: () => _confirmDeleteGroup(context, group),
                    ),
                ],
                const SizedBox(width: 12),
                SizedBox(
                  width: 130,
                  child: Text(
                    CurrencyFormatter.formatBHD(group.balance),
                    textAlign: TextAlign.right,
                    style: AppTypography.financialTableAmount.copyWith(
                      fontWeight: FontWeight.bold,
                      fontSize: isRoot ? 13.5 : 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!isCollapsed) ...[
          // Child GL Accounts inside this group
          ...group.accounts.map((acc) => InkWell(
                onTap: () => widget.onSelectAccount(acc),
                child: Container(
                  padding: EdgeInsets.fromLTRB(34 + depth * 20.0, 9, 14, 9),
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                  ),
                  child: Row(
                    children: [
                      Text(
                        acc.code,
                        style: AppTypography.bodyMedium.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          color: AppColors.primaryAccent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(acc.name, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w500)),
                            ),
                            if (acc.code == '1200' || acc.code == '2010') ...[
                              const SizedBox(width: 8),
                              const StatusBadge(label: 'Control Account', variant: BadgeVariant.information),
                            ],
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 130,
                        child: Text(
                          CurrencyFormatter.formatBHD(acc.currentBalance),
                          textAlign: TextAlign.right,
                          style: AppTypography.financialTableAmount,
                        ),
                      ),
                    ],
                  ),
                ),
              )),

          // Subsidiary Party Ledgers (collapsed under toggle pill so huge lists stay clean)
          if (group.partyLedgers.isNotEmpty) ...[
            InkWell(
              onTap: () => setState(() {
                if (showLedgers) {
                  _expandedLedgerGroups.remove(group.id);
                } else {
                  _expandedLedgerGroups.add(group.id);
                }
              }),
              child: Container(
                padding: EdgeInsets.fromLTRB(34 + depth * 20.0, 8, 14, 8),
                decoration: BoxDecoration(
                  color: AppColors.primaryAccentLight.withValues(alpha: 0.35),
                  border: const Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                ),
                child: Row(
                  children: [
                    Icon(showLedgers ? Icons.expand_more : Icons.chevron_right, size: 16, color: AppColors.primaryAccent),
                    const SizedBox(width: 6),
                    Text(
                      '${group.partyLedgers.length} Party Sub-Ledger(s) (Derived from Control GL — Not Double-Counted)',
                      style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
            if (showLedgers)
              ...group.partyLedgers.map((pl) {
                final matchingParty = store.parties.where((p) => p.id == pl.partyId).firstOrNull;
                return InkWell(
                  onTap: matchingParty == null
                      ? null
                      : () => PartyDetailDialog.show(context, party: matchingParty, initialLedgerType: pl.ledgerType),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(54 + depth * 20.0, 8, 14, 8),
                    decoration: const BoxDecoration(
                      color: AppColors.surface,
                      border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                    ),
                    child: Row(
                      children: [
                        Text(pl.code, style: AppTypography.metadata.copyWith(fontFamily: 'monospace')),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Row(
                            children: [
                              Text(pl.name, style: AppTypography.bodyMedium.copyWith(fontSize: 12.5)),
                              const SizedBox(width: 8),
                              StatusBadge(
                                label: pl.ledgerType == 'CUSTOMER' ? 'AR Sub-Ledger' : 'AP Sub-Ledger',
                                variant: BadgeVariant.neutral,
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: Text(
                            CurrencyFormatter.formatBHD(pl.balance),
                            textAlign: TextAlign.right,
                            style: AppTypography.financialTableAmount.copyWith(fontSize: 12, color: AppColors.secondaryText),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],

          // Recursive child groups
          ...group.children.map((child) => _buildGroupNode(context, child, depth + 1)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rec = widget.tree.reconciliation;
    final arDiff = (rec['arDifference'] as num?)?.toDouble() ?? 0.0;
    final apDiff = (rec['apDifference'] as num?)?.toDouble() ?? 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Wrap(
            spacing: 24,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    arDiff.abs() < 0.005 ? Icons.verified_outlined : Icons.warning_amber_rounded,
                    size: 16,
                    color: arDiff.abs() < 0.005 ? AppColors.success : AppColors.warning,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '1200 AR (${CurrencyFormatter.formatBHD((rec['arControlBalance'] as num?)?.toDouble() ?? 0.0)}) vs Customer Sub-Ledgers (${CurrencyFormatter.formatBHD((rec['sumCustomerLedgers'] as num?)?.toDouble() ?? 0.0)})',
                    style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    apDiff.abs() < 0.005 ? Icons.verified_outlined : Icons.warning_amber_rounded,
                    size: 16,
                    color: apDiff.abs() < 0.005 ? AppColors.success : AppColors.warning,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '2010 AP (${CurrencyFormatter.formatBHD((rec['apControlBalance'] as num?)?.toDouble() ?? 0.0)}) vs Supplier Sub-Ledgers (${CurrencyFormatter.formatBHD((rec['sumSupplierLedgers'] as num?)?.toDouble() ?? 0.0)})',
                    style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.tree.groups.map((root) => _buildGroupNode(context, root, 0)).toList(),
          ),
        ),
      ],
    );
  }
}
