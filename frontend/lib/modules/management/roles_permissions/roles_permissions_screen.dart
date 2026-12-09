import 'package:flutter/material.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/status_badge.dart';

/// Role Management & Permissions adhering to Section 16 of the Blueprint.
/// Professional B2B SaaS implementation with standard 3-panel architecture:
/// [Left: Role List] | [Center: Role Details, Color Palette & Permissions] | [Right: Assigned Members]
class RolesPermissionsScreen extends StatefulWidget {
  final bool embedded;

  const RolesPermissionsScreen({super.key, this.embedded = false});

  @override
  State<RolesPermissionsScreen> createState() => _RolesPermissionsScreenState();
}

class _RolesPermissionsScreenState extends State<RolesPermissionsScreen> {
  RoleModel? _selectedRole;
  final Set<String> _pendingPermissions = {};
  int _pendingColorHex = 0xFF3157C8;
  bool _hasUnsavedChanges = false;
  final Map<String, bool> _categoryExpanded = {};

  static const List<Map<String, dynamic>> _roleColors = [
    {'name': 'Royal Blue', 'hex': 0xFF3157C8},
    {'name': 'Teal', 'hex': 0xFF1ABC9C},
    {'name': 'Emerald', 'hex': 0xFF2ECC71},
    {'name': 'Sky Blue', 'hex': 0xFF3498DB},
    {'name': 'Purple', 'hex': 0xFF9B59B6},
    {'name': 'Fuchsia', 'hex': 0xFFE91E63},
    {'name': 'Golden', 'hex': 0xFFF1C40F},
    {'name': 'Orange', 'hex': 0xFFE67E22},
    {'name': 'Crimson', 'hex': 0xFFE74C3C},
    {'name': 'Cyan', 'hex': 0xFF00BCD4},
    {'name': 'Marine', 'hex': 0xFF206694},
    {'name': 'Slate Gray', 'hex': 0xFF64748B},
    {'name': 'Graphite', 'hex': 0xFF374151},
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = ApexScope.of(context).apexStore;
    if (store.permissionCatalog.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) store.loadTeamAndRbac();
      });
    }
    if (_selectedRole == null && store.roles.isNotEmpty) {
      _selectedRole = store.roles.first;
      _pendingColorHex = _selectedRole!.colorHex;
      _pendingPermissions.addAll(_selectedRole!.permissions);
    }
    for (var cat in store.permissionCatalog) {
      _categoryExpanded.putIfAbsent(cat.key, () => true);
    }
  }

  void _selectRole(RoleModel role) {
    if (_hasUnsavedChanges) {
      _showUnsavedWarning(() {
        setState(() {
          _selectedRole = role;
          _pendingColorHex = role.colorHex;
          _pendingPermissions.clear();
          _pendingPermissions.addAll(role.permissions);
          _hasUnsavedChanges = false;
        });
      });
      return;
    }

    setState(() {
      _selectedRole = role;
      _pendingColorHex = role.colorHex;
      _pendingPermissions.clear();
      _pendingPermissions.addAll(role.permissions);
      _hasUnsavedChanges = false;
    });
  }

  void _selectRoleColor(int hex) {
    if (_selectedRole?.name == 'Owner') return;
    setState(() {
      _pendingColorHex = hex & 0x00FFFFFF;
      _hasUnsavedChanges = true;
    });
  }

  void _togglePermission(String key, bool enabled) {
    if (_selectedRole?.name == 'Owner') return;

    setState(() {
      if (enabled) {
        _pendingPermissions.add(key);
      } else {
        _pendingPermissions.remove(key);
      }
      _hasUnsavedChanges = true;
    });
  }

  void _toggleCategoryAll(PermissionCategory cat, bool enableAll) {
    if (_selectedRole?.name == 'Owner') return;

    setState(() {
      for (var item in cat.items) {
        if (enableAll) {
          _pendingPermissions.add(item.key);
        } else {
          _pendingPermissions.remove(item.key);
        }
      }
      _hasUnsavedChanges = true;
    });
  }

  Future<void> _saveChanges() async {
    final role = _selectedRole;
    if (role == null) return;
    final store = ApexScope.of(context).apexStore;
    final res = await store.updateRole(role.id, {
      'colorHex': _pendingColorHex & 0x00FFFFFF,
      'permissionKeys': _pendingPermissions.toList(),
    });
    if (!mounted) return;
    setState(() {
      _hasUnsavedChanges = false;
      final refreshed = store.roles.where((r) => r.id == role.id);
      if (refreshed.isNotEmpty) {
        _selectedRole = refreshed.first;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.success ? 'Permissions for role "${role.name}" saved.' : res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
      ),
    );
  }

  void _discardChanges() {
    final role = _selectedRole;
    if (role == null) return;
    setState(() {
      _pendingColorHex = role.colorHex;
      _pendingPermissions.clear();
      _pendingPermissions.addAll(role.permissions);
      _hasUnsavedChanges = false;
    });
  }

  void _showUnsavedWarning(VoidCallback onProceed) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unsaved Changes'),
        content: const Text('You have unsaved changes to role color or permissions. Do you want to discard them?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Keep Editing')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              Navigator.pop(ctx);
              onProceed();
            },
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  void _openAddRoleDialog() {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    int chosenColor = 0xFF3157C8;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text('Create New Role', style: AppTypography.sectionHeading),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Role Name (e.g., Shift Supervisor) *'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Role Description'),
                    ),
                    const SizedBox(height: 16),
                    Text('ROLE COLOR', style: AppTypography.tableHeader),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _roleColors.map((colorMap) {
                        final hex = colorMap['hex'] as int;
                        final isSel = chosenColor == hex;
                        return InkWell(
                          onTap: () => setDialogState(() => chosenColor = hex),
                          borderRadius: BorderRadius.circular(15),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: Color(hex),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSel ? Colors.white : Colors.transparent,
                                width: 2.5,
                              ),
                              boxShadow: isSel
                                  ? [BoxShadow(color: Color(hex).withValues(alpha: 0.6), blurRadius: 6, spreadRadius: 1)]
                                  : null,
                            ),
                            child: isSel ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (nameCtrl.text.trim().isNotEmpty) {
                    final store = ApexScope.of(context).apexStore;
                    Navigator.pop(ctx);
                    final res = await store.createRole({
                      'name': nameCtrl.text.trim(),
                      'description': descCtrl.text.trim(),
                      'colorHex': chosenColor & 0x00FFFFFF,
                      'permissionKeys': ['sales.view', 'inventory.view'],
                    });
                    if (!mounted) return;
                    if (res.success && store.roles.isNotEmpty) {
                      final created = store.roles.last;
                      setState(() {
                        _selectedRole = created;
                        _pendingColorHex = created.colorHex;
                        _pendingPermissions.clear();
                        _pendingPermissions.addAll(created.permissions);
                      });
                    }
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res.message),
                        backgroundColor: res.success ? AppColors.success : AppColors.danger,
                      ),
                    );
                  }
                },
                child: const Text('Create Role'),
              ),
            ],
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
    final roles = store.roles;
    if (roles.isEmpty) {
      return const Center(child: Text('No roles loaded for this company yet.'));
    }
    final activeRole = _selectedRole ?? roles.first;
    final assignedMembers = store.members.where((m) => m.roleIds.contains(activeRole.id)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Page Title & Subtitle Bar (Wrap prevents overflow)
        if (!widget.embedded || _hasUnsavedChanges)
          Padding(
            padding: widget.embedded
                ? const EdgeInsets.fromLTRB(24, 10, 24, 10)
                : const EdgeInsets.fromLTRB(28, 24, 28, 16),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                if (!widget.embedded)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Roles & Permissions', style: AppTypography.pageHeading),
                      const SizedBox(height: 4),
                      Text('Control what members can see and do within your company.', style: AppTypography.bodySecondary),
                    ],
                  )
                else
                  Text(
                    'Members is the default base role for all users. Stack extra roles for more permissions.',
                    style: AppTypography.metadata,
                  ),
              if (_hasUnsavedChanges)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.warningLight,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.warningBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.info_outline, size: 16, color: AppColors.warning),
                      const SizedBox(width: 8),
                      Text('Careful — you have unsaved changes!',
                          style: AppTypography.bodyMedium.copyWith(color: AppColors.warning)),
                      const SizedBox(width: 14),
                      OutlinedButton(
                        onPressed: _discardChanges,
                        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                        child: const Text('Reset'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _saveChanges,
                        style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6)),
                        child: const Text('Save Changes'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),

        const Divider(height: 1, color: AppColors.border),

        // Main 3-Column Work Area
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // PANEL 1: Left Role List
              Container(
                width: 280,
                color: AppColors.surface,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('ROLES', style: AppTypography.tableHeader),
                          IconButton(
                            icon: const Icon(Icons.add, size: 18, color: AppColors.primaryAccent),
                            tooltip: 'Add Role',
                            onPressed: _openAddRoleDialog,
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    Expanded(
                      child: ListView.separated(
                        itemCount: roles.length,
                        separatorBuilder: (context, index) => const SizedBox(height: 2),
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                        itemBuilder: (context, idx) {
                          final role = roles[idx];
                          final isSelected = role.id == activeRole.id;
                          final activeColor = isSelected ? _pendingColorHex : role.colorHex;

                          return InkWell(
                            onTap: () => _selectRole(role),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: isSelected ? AppColors.sidebarSelected : Colors.transparent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.drag_indicator, size: 16, color: AppColors.mutedText),
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: Color(activeColor),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      role.name,
                                      style: AppTypography.bodyMedium.copyWith(
                                        color: isSelected ? AppColors.primaryAccent : AppColors.primaryText,
                                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  if (role.isSystem)
                                    const Tooltip(
                                      message: 'System Protected Role',
                                      child: Icon(Icons.shield_outlined, size: 14, color: AppColors.secondaryText),
                                    )
                                  else
                                    Text('${role.memberCount}', style: AppTypography.metadata),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              const VerticalDivider(width: 1, thickness: 1, color: AppColors.border),

              // PANEL 2: Center Configuration (Role Details, Color Palette & Permissions)
              Expanded(
                flex: 5,
                child: Container(
                  color: AppColors.primaryBackground,
                  child: Column(
                    children: [
                      // Role Top Metadata & Role Color Palette Card
                      Container(
                        padding: const EdgeInsets.all(24),
                        color: AppColors.surface,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        color: Color(_pendingColorHex),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(activeRole.name, style: AppTypography.sectionHeading),
                                    const SizedBox(width: 10),
                                    if (activeRole.name == 'Owner')
                                      const StatusBadge(label: 'Immutable Owner Role', variant: BadgeVariant.neutral)
                                    else if (activeRole.name == 'Members')
                                      const StatusBadge(label: 'Default • All Members (@all)', variant: BadgeVariant.neutral),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(activeRole.description, style: AppTypography.bodySecondary),
                            const SizedBox(height: 18),

                            // Role Color Palette
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceSubtle,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text('ROLE COLOR', style: AppTypography.tableHeader),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text('— Members display the badge color of their highest role.',
                                            style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: _roleColors.map((colorMap) {
                                      final name = colorMap['name'] as String;
                                      final hex = colorMap['hex'] as int;
                                      final isSelected = _pendingColorHex == hex;

                                      return Tooltip(
                                        message: name,
                                        child: InkWell(
                                          onTap: () => _selectRoleColor(hex),
                                          borderRadius: BorderRadius.circular(15),
                                          child: Container(
                                            width: 28,
                                            height: 28,
                                            decoration: BoxDecoration(
                                              color: Color(hex),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: isSelected ? Colors.white : Colors.transparent,
                                                width: 2.5,
                                              ),
                                              boxShadow: isSelected
                                                  ? [
                                                      BoxShadow(
                                                        color: Color(hex).withValues(alpha: 0.7),
                                                        blurRadius: 8,
                                                        spreadRadius: 1,
                                                      )
                                                    ]
                                                  : null,
                                            ),
                                            child: isSelected
                                                ? const Icon(Icons.check, size: 16, color: Colors.white)
                                                : null,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      const Divider(height: 1, color: AppColors.border),

                      // Permissions Accordion List
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.all(24),
                          itemCount: store.permissionCatalog.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 16),
                          itemBuilder: (context, idx) {
                            final cat = store.permissionCatalog[idx];
                            final isExpanded = _categoryExpanded[cat.key] ?? true;
                            final enabledCount = cat.items.where((i) => _pendingPermissions.contains(i.key)).length;
                            final isAllEnabled = enabledCount == cat.items.length;

                            return Container(
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Column(
                                children: [
                                  // Category Header Bar
                                  InkWell(
                                    onTap: () => setState(() => _categoryExpanded[cat.key] = !isExpanded),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                      child: Row(
                                        children: [
                                          Icon(
                                            isExpanded ? Icons.expand_more : Icons.chevron_right,
                                            color: AppColors.secondaryText,
                                            size: 20,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(cat.title, style: AppTypography.cardHeading),
                                          const SizedBox(width: 10),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: enabledCount > 0 ? AppColors.primaryAccentLight : AppColors.surfaceSubtle,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              '$enabledCount of ${cat.items.length} enabled',
                                              style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          const Spacer(),
                                          if (activeRole.name != 'Owner')
                                            TextButton(
                                              onPressed: () => _toggleCategoryAll(cat, !isAllEnabled),
                                              child: Text(
                                                isAllEnabled ? 'Disable All' : 'Enable All',
                                                style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),

                                  // Expanded Permission Toggles
                                  if (isExpanded) ...[
                                    const Divider(height: 1, color: AppColors.borderSubtle),
                                    ...cat.items.map((item) {
                                      final isEnabled = _pendingPermissions.contains(item.key);

                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                                        decoration: const BoxDecoration(
                                          border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(item.label, style: AppTypography.bodyMedium),
                                                  const SizedBox(height: 2),
                                                  Text(item.description, style: AppTypography.metadata),
                                                ],
                                              ),
                                            ),
                                            Switch.adaptive(
                                              value: isEnabled,
                                              activeTrackColor: AppColors.primaryAccent,
                                              onChanged: activeRole.name == 'Owner'
                                                  ? null
                                                  : (val) => _togglePermission(item.key, val),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const VerticalDivider(width: 1, thickness: 1, color: AppColors.border),

              // PANEL 3: Right Assigned Members
              Container(
                width: 280,
                color: AppColors.surface,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text('MEMBERS (${assignedMembers.length})',
                                style: AppTypography.tableHeader, overflow: TextOverflow.ellipsis),
                          ),
                          TextButton(
                            onPressed: () {},
                            child: Text('+ Assign', style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent)),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    Expanded(
                      child: assignedMembers.isEmpty
                          ? Center(
                              child: Text('No members have this role yet', style: AppTypography.metadata),
                            )
                          : ListView.separated(
                              itemCount: assignedMembers.length,
                              separatorBuilder: (context, index) => const Divider(height: 1, color: AppColors.borderSubtle),
                              itemBuilder: (context, idx) {
                                final member = assignedMembers[idx];
                                return Material(
                                  color: Colors.transparent,
                                  child: ListTile(
                                    dense: true,
                                    leading: CircleAvatar(
                                      radius: 14,
                                      backgroundColor: Color(_pendingColorHex).withValues(alpha: 0.2),
                                      child: Text(
                                        member.initials,
                                        style: AppTypography.metadata.copyWith(
                                          color: Color(_pendingColorHex),
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    title: Text(member.name, style: AppTypography.bodyMedium),
                                    subtitle: Text(member.email, style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
