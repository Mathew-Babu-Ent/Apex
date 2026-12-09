import 'package:flutter/material.dart';
import '../network/api_client.dart';
import '../services/apex_scope.dart';
import '../sync/sync_engine.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/update_lock_overlay.dart';
import '../../modules/dashboard/dashboard_screen.dart';
import '../../modules/pos/pos_screen.dart';
import '../../modules/invoicing/invoicing_screen.dart';
import '../../modules/purchases/purchases_screen.dart';
import '../../modules/expenses/expenses_screen.dart';
import '../../modules/inventory/inventory_screen.dart';
import '../../modules/management/parties/receivables_screen.dart';
import '../../modules/management/parties/payables_screen.dart';
import '../../modules/finance/financial_overview_screen.dart';
import '../../modules/finance/reports/reports_screen.dart';
import '../../modules/finance/chart_of_accounts_screen.dart';
import '../../modules/finance/journal_entries_screen.dart';
import '../../modules/finance/accounts_screen.dart';
import '../../modules/finance/banking_screen.dart';
import '../../modules/management/members/members_screen.dart';
import '../../modules/activity_logs/activity_logs_screen.dart';
import '../../modules/settings/user_settings_screen.dart';

/// Main Application Shell adhering to updated V1.1 specifications:
/// - Branch selection dropdown removed under header (deferred to V2).
/// - 17px window resize overflow completely eliminated by using flexible Row layout.
/// - Full multi-page navigation across Overview, Operations, Finance, and Management.
/// - User profile & settings dock at the bottom of the sidebar with Logout.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  String _activeModuleKey = 'dashboard';
  bool _isSidebarCollapsed = false;
  final Set<String> _visitedModules = {'dashboard'};
  final Map<String, Widget> _cachedModuleWidgets = {};
  String _boundCompanyId = '';

  static const List<String> _moduleOrder = [
    'dashboard',
    'pos',
    'invoicing',
    'purchases',
    'expenses',
    'inventory',
    'receivables',
    'payables',
    'customers',
    'financial_overview',
    'reports',
    'chart_of_accounts',
    'journal_entries',
    'accounts',
    'banking',
    'members',
    'roles',
    'logs',
    'settings',
  ];

  void _navigateTo(String moduleKey) {
    setState(() {
      _activeModuleKey = moduleKey;
      _visitedModules.add(moduleKey);
    });
  }

  IconData _iconForNotification(String kind) {
    switch (kind) {
      case 'reminder':
        return Icons.event_available_outlined;
      case 'low_stock':
        return Icons.warning_amber_outlined;
      case 'overdue_invoice':
        return Icons.error_outline;
      default:
        return Icons.notifications_outlined;
    }
  }

  Color _colorForNotification(String kind) {
    switch (kind) {
      case 'reminder':
        return AppColors.primaryAccent;
      case 'low_stock':
        return AppColors.warning;
      case 'overdue_invoice':
        return AppColors.danger;
      default:
        return AppColors.secondaryText;
    }
  }

  void _openNotificationsPopup() {
    final store = ApexScope.of(context).apexStore;
    final notifications = store.liveNotifications;
    final unread = store.unreadNotificationCount;

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        backgroundColor: AppColors.surface,
        child: Container(
          width: 460,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.notifications_active_outlined, size: 20, color: AppColors.primaryAccent),
                      const SizedBox(width: 8),
                      Text('Notifications', style: AppTypography.sectionHeading),
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.danger,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text('$unread', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ],
                  ),
                  if (unread > 0)
                    TextButton(
                      onPressed: () {
                        store.markAllNotificationsRead();
                        Navigator.pop(ctx);
                      },
                      child: Text('Mark all as read', style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent)),
                    ),
                ],
              ),
              const Divider(height: 20, color: AppColors.borderSubtle),
              if (notifications.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.notifications_none_outlined, size: 36, color: AppColors.mutedText),
                        const SizedBox(height: 10),
                        Text('No active alerts', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(
                          'Due purchase reminders, low stock items, and overdue invoices appear here automatically.',
                          style: AppTypography.metadata,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              else
                SizedBox(
                  height: 280,
                  child: ListView.separated(
                    itemCount: notifications.length,
                    separatorBuilder: (_, _) => const Divider(height: 16, color: AppColors.borderSubtle),
                    itemBuilder: (context, idx) {
                      final item = notifications[idx];
                      final color = _colorForNotification(item.kind);
                      return InkWell(
                        onTap: () {
                          Navigator.pop(ctx);
                          _navigateTo(item.targetModule);
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(_iconForNotification(item.kind), size: 16, color: color),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.title,
                                            style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(item.timeLabel, style: AppTypography.metadata),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(item.subtitle, style: AppTypography.bodySecondary.copyWith(fontSize: 12)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmLogout() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log Out of APEX'),
        content: const Text('Are you sure you want to sign out and return to the login screen?'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () async {
              final scope = ApexScope.of(context);
              Navigator.pop(ctx);
              scope.apexStore.clearWorkspace();
              await scope.authService.logout();
            },
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }

  Widget _buildModuleWidget(String key) {
    switch (key) {
      case 'dashboard':
        return DashboardScreen(onNavigate: _navigateTo);
      case 'pos':
        return PosScreen(onNavigate: _navigateTo);
      case 'invoicing':
        return InvoicingScreen();
      case 'purchases':
        return PurchasesScreen();
      case 'expenses':
        return ExpensesScreen();
      case 'inventory':
        return InventoryScreen(onNavigate: _navigateTo);
      case 'receivables':
      case 'customers':
        return ReceivablesScreen(onNavigate: _navigateTo);
      case 'payables':
        return PayablesScreen(onNavigate: _navigateTo);
      case 'financial_overview':
        return FinancialOverviewScreen(onNavigate: _navigateTo);
      case 'reports':
        return ReportsScreen(onNavigate: _navigateTo);
      case 'chart_of_accounts':
        return ChartOfAccountsScreen(onNavigate: _navigateTo);
      case 'journal_entries':
        return JournalEntriesScreen(onNavigate: _navigateTo);
      case 'accounts':
        return AccountsLedgerScreen(onNavigate: _navigateTo);
      case 'banking':
        return BankingScreen(onNavigate: _navigateTo);
      case 'members':
        return MembersScreen(onNavigate: _navigateTo);
      case 'roles':
        return MembersScreen(onNavigate: _navigateTo, initialTab: 1);
      case 'logs':
        return ActivityLogsScreen();
      case 'settings':
        return UserSettingsScreen();
      default:
        return DashboardScreen(onNavigate: _navigateTo);
    }
  }

  /// Lazily mounts and caches visited tabs in fixed `IndexedStack` slots so switching
  /// between screens never shifts indices, reconstructs sibling subtrees, or reloads data.
  Widget _buildActiveScreen(String companyId) {
    if (_boundCompanyId != companyId) {
      _boundCompanyId = companyId;
      _cachedModuleWidgets.clear();
      _visitedModules
        ..clear()
        ..add(_activeModuleKey);
    }
    _visitedModules.add(_activeModuleKey);

    final activeIndex = _moduleOrder.indexOf(_activeModuleKey);

    return IndexedStack(
      index: activeIndex < 0 ? 0 : activeIndex,
      children: _moduleOrder
          .map(
            (key) => _visitedModules.contains(key)
                ? _cachedModuleWidgets.putIfAbsent(
                    key,
                    () => KeyedSubtree(
                      key: ValueKey('tab-$companyId-$key'),
                      child: _buildModuleWidget(key),
                    ),
                  )
                : const SizedBox.shrink(),
          )
          .toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = ApexScope.of(context);
    final auth = scope.authService;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Fixed Collapsible Left Sidebar (No top bar; bottom dock)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: _isSidebarCollapsed ? 72 : 240,
                decoration: BoxDecoration(
                  color: AppColors.sidebarBackground,
                  border: Border(right: BorderSide(color: AppColors.border, width: 1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                // 1. Sidebar Header with Notification & Collapse Buttons (No branch box)
                _buildSidebarHeader(),

                const Divider(height: 1, color: AppColors.borderSubtle),

                // 2. Navigation Items
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                    children: [
                      _buildNavCategory('OVERVIEW'),
                      _buildNavItem(key: 'dashboard', label: 'Dashboard', icon: Icons.grid_view_rounded),

                      const SizedBox(height: 12),
                      _buildNavCategory('OPERATIONS'),
                      if (auth.hasAnyPermission(['sales.view', 'sales.create']))
                        _buildNavItem(key: 'pos', label: 'Point of Sale', icon: Icons.point_of_sale_outlined),
                      if (auth.hasAnyPermission(['invoicing.view', 'invoicing.create']))
                        _buildNavItem(key: 'invoicing', label: 'Invoices', icon: Icons.receipt_long_outlined),
                      if (auth.hasAnyPermission(['purchases.view', 'purchases.create']))
                        _buildNavItem(key: 'purchases', label: 'Purchases', icon: Icons.shopping_bag_outlined),
                      if (auth.hasAnyPermission(['expenses.view', 'expenses.create']))
                        _buildNavItem(key: 'expenses', label: 'Expenses', icon: Icons.payments_outlined),
                      if (auth.hasAnyPermission(['inventory.view', 'inventory.create']))
                        _buildNavItem(key: 'inventory', label: 'Inventory', icon: Icons.inventory_2_outlined),
                      if (auth.hasAnyPermission(['invoicing.view', 'sales.view']))
                        _buildNavItem(key: 'receivables', label: 'Receivables', icon: Icons.account_balance_wallet_outlined),
                      if (auth.hasAnyPermission(['purchases.view', 'accounting.accounts.view']))
                        _buildNavItem(key: 'payables', label: 'Payables', icon: Icons.request_quote_outlined),

                      const SizedBox(height: 12),
                      if (auth.hasAnyPermission([
                        'analytics.financial.view',
                        'accounting.accounts.view',
                        'accounting.journal.view',
                        'accounting.reports.view',
                      ])) ...[
                        _buildNavCategory('FINANCE'),
                        _buildNavItem(key: 'financial_overview', label: 'Financial Overview', icon: Icons.analytics_outlined),
                        if (auth.hasPermission('accounting.reports.view'))
                          _buildNavItem(key: 'reports', label: 'Reports', icon: Icons.assessment_outlined),
                        _buildNavItem(key: 'chart_of_accounts', label: 'Chart of Accounts', icon: Icons.account_tree_outlined),
                        _buildNavItem(key: 'journal_entries', label: 'Journal Entries', icon: Icons.edit_note_outlined),
                        _buildNavItem(key: 'accounts', label: 'Accounts & Ledgers', icon: Icons.menu_book_outlined),
                        _buildNavItem(key: 'banking', label: 'Banking & Cash', icon: Icons.account_balance_outlined),
                        const SizedBox(height: 12),
                      ],
                      _buildNavCategory('MANAGEMENT'),
                      if (auth.hasAnyPermission(['company.members', 'company.roles']))
                        _buildNavItem(key: 'members', label: 'Members & Roles', icon: Icons.groups_outlined),
                      if (auth.hasPermission('accounting.audit.view'))
                        _buildNavItem(key: 'logs', label: 'Activity Logs', icon: Icons.history_outlined),
                    ],
                  ),
                ),

                const Divider(height: 1, color: AppColors.borderSubtle),

                // 3. User Profile & Settings Dock at Bottom
                _buildUserProfileDock(),
              ],
            ),
          ),

          // Main Content Area (Update Banner + Active Module Screen)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                UpdateGraceBanner(updateService: scope.updateService),
                Expanded(
                  child: Container(
                    color: AppColors.primaryBackground,
                    child: ListenableBuilder(
                      listenable: scope.apexStore,
                      builder: (context, _) => _buildActiveScreen(auth.currentCompany?.id ?? ''),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
          Positioned(
            right: 20,
            bottom: 20,
            child: IgnorePointer(
              child: ValueListenableBuilder<int>(
                valueListenable: ApiClient.activeRequestsCount,
                builder: (context, count, _) {
                  final active = count > 0;
                  if (!active) return const SizedBox.shrink();
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primaryText,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          count > 1 ? 'Syncing ($count)...' : 'Loading...',
                          style: AppTypography.metadata.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Sidebar Header: Logo, Notification Bell & Collapse Action (Branch box deleted)
  Widget _buildSidebarHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: _isSidebarCollapsed
          ? Column(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.primaryAccent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Center(
                    child: Icon(Icons.change_history_rounded, size: 20, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 10),
                IconButton(
                  icon: const Icon(Icons.notifications_none, size: 20, color: AppColors.secondaryText),
                  onPressed: _openNotificationsPopup,
                  tooltip: 'Notifications',
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right, size: 20, color: AppColors.secondaryText),
                  onPressed: () => setState(() => _isSidebarCollapsed = false),
                  tooltip: 'Expand Sidebar',
                ),
              ],
            )
          : Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: AppColors.primaryAccent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Center(
                    child: Icon(Icons.change_history_rounded, size: 17, color: Colors.white),
                  ),
                ),
                const SizedBox(width: 9),
                Text(
                  'APEX',
                  style: AppTypography.brandLogo.copyWith(
                    fontSize: 15.5,
                    letterSpacing: 2.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                // Notification Button with unread badge
                Builder(
                  builder: (context) {
                    final unread = ApexScope.of(context).apexStore.unreadNotificationCount;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.notifications_outlined, size: 19, color: AppColors.secondaryText),
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          padding: EdgeInsets.zero,
                          onPressed: _openNotificationsPopup,
                          tooltip: 'Notifications',
                        ),
                        if (unread > 0)
                          Positioned(
                            right: 4,
                            top: 4,
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: const BoxDecoration(
                                color: AppColors.danger,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                // Collapse Sidebar Button
                IconButton(
                  icon: const Icon(Icons.chevron_left, size: 20, color: AppColors.secondaryText),
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  onPressed: () => setState(() => _isSidebarCollapsed = true),
                  tooltip: 'Collapse Sidebar',
                ),
              ],
            ),
    );
  }

  // User Profile Dock at the Bottom of Left Sidebar
  Widget _buildUserProfileDock() {
    final auth = ApexScope.of(context).authService;
    final initials = auth.currentUserInitials;
    final fullName = auth.currentUser?.fullName ?? 'Signed-in User';
    final roleBadge = auth.roles.isNotEmpty ? auth.roles.join(', ') : 'Member';

    if (_isSidebarCollapsed) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: AppColors.primaryAccent,
              child: Text(initials, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(height: 6),
            IconButton(
              icon: const Icon(Icons.settings_outlined, size: 18, color: AppColors.secondaryText),
              onPressed: () => _navigateTo('settings'),
              tooltip: 'Settings & Manual',
            ),
            IconButton(
              icon: const Icon(Icons.logout, size: 18, color: AppColors.secondaryText),
              onPressed: _confirmLogout,
              tooltip: 'Sign Out',
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      color: AppColors.surfaceSubtle,
      child: Row(
        children: [
          // User Avatar with Online status
          Stack(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.primaryAccent,
                child: Text(initials, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: AppColors.success,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.surface, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
          // Name and Role Badge
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  fullName,
                  style: AppTypography.bodyMedium.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  roleBadge,
                  style: AppTypography.metadata.copyWith(fontSize: 10, color: AppColors.primaryAccent, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          // Cloud Sync Status
          Builder(
            builder: (context) {
              final sync = ApexScope.of(context).apexStore.syncEngine;
              final isSyncing = sync.status == SyncStatus.syncing;
              final isOffline = !sync.isOnline || sync.status == SyncStatus.offline;
              return IconButton(
                icon: isSyncing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        isOffline ? Icons.cloud_off_outlined : Icons.cloud_done_outlined,
                        size: 17,
                        color: isOffline ? AppColors.warning : AppColors.success,
                      ),
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                tooltip: isSyncing
                    ? 'Syncing with cloud...'
                    : isOffline
                        ? 'Offline Mode (${sync.pendingCount} queued)'
                        : 'Cloud Connected',
                onPressed: () => sync.syncNow(),
              );
            },
          ),
          // Settings Gear Button
          IconButton(
            icon: const Icon(Icons.settings_outlined, size: 18, color: AppColors.secondaryText),
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            padding: EdgeInsets.zero,
            tooltip: 'Settings & Manual',
            onPressed: () => _navigateTo('settings'),
          ),
          // Logout Button
          IconButton(
            icon: const Icon(Icons.logout, size: 17, color: AppColors.secondaryText),
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            padding: EdgeInsets.zero,
            tooltip: 'Sign Out',
            onPressed: _confirmLogout,
          ),
        ],
      ),
    );
  }

  Widget _buildNavCategory(String title) {
    if (_isSidebarCollapsed) return const SizedBox(height: 6);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Text(title, style: AppTypography.tableHeader.copyWith(fontSize: 9.5, letterSpacing: 0.8)),
    );
  }

  Widget _buildNavItem({required String key, required String label, required IconData icon}) {
    final bool isSelected = _activeModuleKey == key;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        onTap: () => _navigateTo(key),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: _isSidebarCollapsed ? 0 : 10, vertical: 7.5),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.sidebarSelected : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisAlignment: _isSidebarCollapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 17,
                color: isSelected ? AppColors.primaryAccent : AppColors.secondaryText,
              ),
              if (!_isSidebarCollapsed) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: AppTypography.navItem.copyWith(
                      color: isSelected ? AppColors.primaryAccent : AppColors.sidebarText,
                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                      fontSize: 12.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
