import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/services/apex_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/date_range_filter_button.dart';
import '../../../core/widgets/status_badge.dart';
import '../roles_permissions/roles_permissions_screen.dart';

/// Unified Employee, Role & Permission Management Screen.
/// - `Members` is the Discord-style `@all` default role automatically attached to every user.
/// - Users can hold multiple roles; effective permissions are the union across all assigned roles.
class MembersScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;
  final int initialTab;

  const MembersScreen({super.key, this.onNavigate, this.initialTab = 0});

  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  String _selectedTab = 'All Members';
  String _searchQuery = '';
  DateTimeRange? _dateRange;

  void _openInviteDialog() {
    final store = ApexScope.of(context).apexStore;
    final assignableRoles = store.roles.where((r) => r.name != 'Owner').toList();
    if (assignableRoles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No non-Owner roles available to assign yet.')),
      );
      return;
    }

    final emailCtrl = TextEditingController();
    final daysCtrl = TextEditingController();
    String selectedRole = assignableRoles.first.id;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Invite Company Member', style: AppTypography.sectionHeading),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: emailCtrl,
                decoration: const InputDecoration(labelText: 'Member Email Address *'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedRole,
                decoration: const InputDecoration(labelText: 'Initial Role Assignment'),
                items: assignableRoles
                    .map((r) => DropdownMenuItem(value: r.id, child: Text(r.name, style: AppTypography.body)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) selectedRole = val;
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: daysCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Optional JIT Access Duration (days)',
                  hintText: 'Leave blank for permanent membership',
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (emailCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              final days = int.tryParse(daysCtrl.text.trim());
              final email = emailCtrl.text.trim();
              final res = await store.inviteMember(
                email: email,
                roleId: selectedRole,
                validDays: days,
              );
              if (!mounted) return;
              if (res.success && res.inviteToken != null) {
                _showInviteLinkDialog(email, res.inviteToken!);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res.message),
                    backgroundColor: res.success ? AppColors.success : AppColors.danger,
                    duration: const Duration(seconds: 4),
                  ),
                );
              }
            },
            child: const Text('Send Invitation'),
          ),
        ],
      ),
    );
  }

  void _showInviteLinkDialog(String email, String token) {
    final inviteLink = 'https://apex.bh/invite?token=$token';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.link, color: AppColors.primaryAccent),
            SizedBox(width: 8),
            Text('Invitation Link Created'),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'An invitation was created for $email. Share the link below to allow them to set up their account and join.',
                style: AppTypography.bodySecondary,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: TextEditingController(text: inviteLink),
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Invitation Link',
                  suffixIcon: Icon(Icons.copy, size: 18),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy Invitation Link'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: inviteLink));
              if (!ctx.mounted || !mounted) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Invitation link copied to clipboard!'),
                  backgroundColor: AppColors.success,
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  void _openTransferOwnershipDialog() {
    final store = ApexScope.of(context).apexStore;
    final otherMembers = store.members
        .where((m) =>
            m.status.toUpperCase() == 'ACTIVE' &&
            m.userId.isNotEmpty)
        .toList();

    if (otherMembers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No active members available to transfer ownership to. Please invite and activate a member first.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    String selectedMemberUserId = otherMembers.first.userId;
    bool isTransferring = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.swap_horiz, color: AppColors.warning),
              SizedBox(width: 8),
              Text('Transfer Company Ownership'),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Transferring ownership grants complete administrative authority to the selected member. You will remain an active member under your remaining roles.',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  value: selectedMemberUserId,
                  decoration: const InputDecoration(labelText: 'Select New Company Owner *'),
                  items: otherMembers.map((m) {
                    return DropdownMenuItem<String>(
                      value: m.userId,
                      child: Text('${m.name} (${m.email})'),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setModalState(() => selectedMemberUserId = val);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: isTransferring ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: isTransferring
                  ? null
                  : () async {
                      setModalState(() => isTransferring = true);
                      final res = await store.transferOwnership(selectedMemberUserId);
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.message),
                          backgroundColor: res.success ? AppColors.success : AppColors.danger,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
              child: Text(isTransferring ? 'Transferring...' : 'Confirm Transfer'),
            ),
          ],
        ),
      ),
    );
  }

  void _openManageRolesDialog(MemberModel member) {
    final store = ApexScope.of(context).apexStore;
    final membersBaseRole = store.roles.where((r) => r.name == 'Members').firstOrNull;
    final selectedRoleIds = <String>{
      ...member.roleIds,
      if (membersBaseRole != null) membersBaseRole.id,
    };
    bool isSaving = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final effectivePerms = <String>{};
          for (final rId in selectedRoleIds) {
            final role = store.roles.where((r) => r.id == rId).firstOrNull;
            if (role != null) {
              effectivePerms.addAll(role.permissions);
            }
          }

          return AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.admin_panel_settings_outlined, color: AppColors.primaryAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Manage Roles — ${member.name}',
                    style: AppTypography.sectionHeading,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Select one or more roles. Permissions from all assigned roles combine automatically.',
                    style: AppTypography.bodySecondary,
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView(
                      shrinkWrap: true,
                      children: store.roles.map((role) {
                        final isBaseMembers = role.name == 'Members';
                        final isChecked = isBaseMembers || selectedRoleIds.contains(role.id);
                        return CheckboxListTile(
                          dense: true,
                          value: isChecked,
                          onChanged: isSaving || isBaseMembers
                              ? null
                              : (val) {
                                  setDialogState(() {
                                    if (val == true) {
                                      selectedRoleIds.add(role.id);
                                    } else {
                                      selectedRoleIds.remove(role.id);
                                    }
                                  });
                                },
                          secondary: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Color(role.colorHex),
                              shape: BoxShape.circle,
                            ),
                          ),
                          title: Row(
                            children: [
                              Text(role.name, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                              if (isBaseMembers) ...[
                                const SizedBox(width: 8),
                                const StatusBadge(label: 'Default @all', variant: BadgeVariant.neutral),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            isBaseMembers
                                ? 'Always active for all members (${role.permissions.length} base perms)'
                                : '${role.permissions.length} permissions • ${role.description}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.metadata,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const Divider(height: 20),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Combined Effective Permissions: ${effectivePerms.length} capabilities across ${selectedRoleIds.length} role(s)',
                      style: AppTypography.bodyMedium.copyWith(
                        color: AppColors.primaryAccent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        setDialogState(() => isSaving = true);
                        final res = await store.updateMemberRoles(member.id, selectedRoleIds.toList());
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(res.message),
                            backgroundColor: res.success ? AppColors.success : AppColors.danger,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                child: Text(isSaving ? 'Saving...' : 'Save Roles'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _viewMemberPermissions(MemberModel member) {
    final store = ApexScope.of(context).apexStore;
    final Set<String> grantedKeys = {};
    for (var rId in member.roleIds) {
      final matches = store.roles.where((r) => r.id == rId);
      if (matches.isNotEmpty) {
        grantedKeys.addAll(matches.first.permissions);
      }
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: Container(
          width: 550,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: AppColors.primaryAccentLight,
                        child: Text(member.initials, style: AppTypography.cardHeading.copyWith(color: AppColors.primaryAccent)),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(member.name, style: AppTypography.sectionHeading),
                          Text(member.email, style: AppTypography.metadata),
                        ],
                      ),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 16),
              Text('Assigned Roles & Effective Access', style: AppTypography.cardHeading),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: member.roleIds.map((rId) {
                  final matches = store.roles.where((r) => r.id == rId);
                  if (matches.isEmpty) return const SizedBox.shrink();
                  final role = matches.first;
                  return Chip(
                    label: Text(role.name, style: AppTypography.metadata.copyWith(color: Color(role.colorHex), fontWeight: FontWeight.w600)),
                    backgroundColor: Color(role.colorHex).withValues(alpha: 0.1),
                    side: BorderSide(color: Color(role.colorHex).withValues(alpha: 0.3)),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Text('Granted Capabilities (${grantedKeys.length})', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SizedBox(
                height: 220,
                child: ListView(
                  children: grantedKeys.map((key) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle, size: 14, color: AppColors.success),
                          const SizedBox(width: 8),
                          Text(key, style: AppTypography.body),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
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

    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
            color: AppColors.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Members & Roles', style: AppTypography.pageHeading),
                        const SizedBox(height: 4),
                        Text(
                          'Every member has the default Members (@all) role; assign additional roles to combine permissions.',
                          style: AppTypography.bodySecondary,
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: _openTransferOwnershipDialog,
                          icon: const Icon(Icons.swap_horiz, size: 18),
                          label: const Text('Transfer Ownership'),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: _openInviteDialog,
                          icon: const Icon(Icons.person_add_outlined, size: 18),
                          label: const Text('Invite Member'),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TabBar(
                  isScrollable: true,
                  labelColor: AppColors.primaryAccent,
                  unselectedLabelColor: AppColors.secondaryText,
                  indicatorColor: AppColors.primaryAccent,
                  tabs: [
                    Tab(
                      icon: const Icon(Icons.groups_outlined, size: 18),
                      text: 'Members (${store.members.length})',
                    ),
                    Tab(
                      icon: const Icon(Icons.shield_outlined, size: 18),
                      text: 'Roles & Permissions (${store.roles.length})',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Expanded(
            child: TabBarView(
              children: [
                _buildMembersTab(store),
                const RolesPermissionsScreen(embedded: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMembersTab(ApexStore store) {
    final activeCount = store.members.where((m) => m.status.toUpperCase() == 'ACTIVE').length;
    final pendingCount = store.members.where((m) => m.status.toUpperCase() == 'PENDING').length;

    final filteredMembers = store.members.where((m) {
      final s = m.status.toUpperCase();
      if (_selectedTab == 'Active' && s != 'ACTIVE') return false;
      if (_selectedTab == 'Pending' && s != 'PENDING') return false;
      if (_selectedTab == 'Suspended' && s != 'SUSPENDED') return false;

      if (!matchesDateRange(m.joinedDate, _dateRange)) return false;
      final q = _searchQuery.toLowerCase();
      return m.name.toLowerCase().contains(q) || m.email.toLowerCase().contains(q);
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [

          // Summary Metric Cards (Section 15.1)
          Row(
            children: [
              _buildSmallSummaryCard('Total Members', '${store.members.length}', Icons.groups_outlined),
              const SizedBox(width: 16),
              _buildSmallSummaryCard('Active Members', '$activeCount', Icons.verified_user_outlined, color: AppColors.success),
              const SizedBox(width: 16),
              _buildSmallSummaryCard('Pending Invitations', '$pendingCount', Icons.mail_outline, color: AppColors.warning),
              const SizedBox(width: 16),
              _buildSmallSummaryCard('Suspended', '0', Icons.block, color: AppColors.secondaryText),
            ],
          ),

          const SizedBox(height: 24),

          // Search & Filter Tabs
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Filter Tabs
              Row(
                children: ['All Members', 'Active', 'Pending', 'Suspended'].map((tab) {
                  final isSelected = _selectedTab == tab;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(tab),
                      selected: isSelected,
                      onSelected: (_) => setState(() => _selectedTab = tab),
                      backgroundColor: AppColors.surface,
                      selectedColor: AppColors.primaryAccentLight,
                      side: BorderSide(color: isSelected ? AppColors.primaryAccent : AppColors.border),
                      labelStyle: AppTypography.buttonText.copyWith(
                        color: isSelected ? AppColors.primaryAccent : AppColors.secondaryText,
                      ),
                    ),
                  );
                }).toList(),
              ),

              // Search Input + Joined Date Range Picker
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      onChanged: (val) => setState(() => _searchQuery = val),
                      decoration: const InputDecoration(
                        hintText: 'Search members by name or email...',
                        prefixIcon: Icon(Icons.search, size: 18, color: AppColors.secondaryText),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DateRangeFilterButton(
                    selectedRange: _dateRange,
                    onChanged: (range) => setState(() => _dateRange = range),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Members Directory Table
          AppCard(
            padding: EdgeInsets.zero,
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(2.5),
                1: FlexColumnWidth(2.2),
                2: FlexColumnWidth(2.2),
                3: FlexColumnWidth(1.2),
                4: FlexColumnWidth(1.5),
                5: FlexColumnWidth(1.2),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                  ),
                  children: [
                    Padding(padding: const EdgeInsets.all(14), child: Text('Member', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Email', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Assigned Roles', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Status', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Last Active', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Actions', style: AppTypography.tableHeader)),
                  ],
                ),
                ...filteredMembers.map((member) {
                  return TableRow(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                    ),
                    children: [
                      // Member Avatar & Name
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 16,
                              backgroundColor: AppColors.primaryAccentLight,
                              child: Text(
                                member.initials,
                                style: AppTypography.metadata.copyWith(
                                  color: AppColors.primaryAccent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(member.name, style: AppTypography.bodyMedium),
                            ),
                          ],
                        ),
                      ),
                      // Email
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                        child: Text(member.email, style: AppTypography.bodySecondary),
                      ),
                      // Assigned Roles (Multi-Role Badges)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: member.roleIds.map<Widget>((rId) {
                            final matches = store.roles.where((r) => r.id == rId);
                            if (matches.isEmpty) return const SizedBox.shrink();
                            final role = matches.first;
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Color(role.colorHex).withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: Color(role.colorHex).withValues(alpha: 0.3)),
                              ),
                              child: Text(
                                role.name,
                                style: AppTypography.metadata.copyWith(
                                  color: Color(role.colorHex),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      // Status Badge
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                        child: StatusBadge.fromStatus(member.status),
                      ),
                      // Last Active
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                        child: Text(member.lastActive, style: AppTypography.metadata),
                      ),
                      // Actions Menu
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Wrap(
                          spacing: 4,
                          children: [
                            TextButton(
                              onPressed: () => _openManageRolesDialog(member),
                              child: Text('Roles', style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent)),
                            ),
                            TextButton(
                              onPressed: () => _viewMemberPermissions(member),
                              child: Text('Inspect', style: AppTypography.buttonText.copyWith(color: AppColors.secondaryText)),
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
        ],
      ),
    );
  }

  Widget _buildSmallSummaryCard(String title, String count, IconData icon, {Color? color}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTypography.metadata),
                const SizedBox(height: 6),
                Text(count, style: AppTypography.sectionHeading.copyWith(color: color ?? AppColors.primaryText)),
              ],
            ),
            Icon(icon, size: 20, color: color ?? AppColors.secondaryText),
          ],
        ),
      ),
    );
  }
}
