import 'package:flutter/material.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/status_badge.dart';

/// Single Onboarding Step Specification.
class OnboardingStepItem {
  final String id;
  final String title;
  final String description;
  final String primaryActionLabel;
  final String primaryTargetModule;
  final String? secondaryActionLabel;
  final String? secondaryTargetModule;
  final IconData icon;

  const OnboardingStepItem({
    required this.id,
    required this.title,
    required this.description,
    required this.primaryActionLabel,
    required this.primaryTargetModule,
    this.secondaryActionLabel,
    this.secondaryTargetModule,
    required this.icon,
  });
}

/// Instagram-style segmented progress bar.
/// Renders a series of distinct capsule segments with uniform spacing.
class InstagramProgressBar extends StatelessWidget {
  final int totalSegments;
  final int completedSegments;
  final int activeSegment;
  final Color activeColor;
  final Color inactiveColor;
  final double height;
  final double gap;

  const InstagramProgressBar({
    super.key,
    required this.totalSegments,
    required this.completedSegments,
    this.activeSegment = 0,
    this.activeColor = AppColors.primaryAccent,
    this.inactiveColor = AppColors.border,
    this.height = 6.0,
    this.gap = 4.0,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List.generate(totalSegments, (index) {
        final bool isCompleted = index < completedSegments;
        final bool isActive = index == activeSegment && !isCompleted;
        final Color color = isCompleted
            ? activeColor
            : (isActive ? activeColor.withValues(alpha: 0.45) : inactiveColor);

        return Expanded(
          child: Container(
            margin: EdgeInsets.only(right: index == totalSegments - 1 ? 0 : gap),
            height: height,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(height / 2),
            ),
          ),
        );
      }),
    );
  }
}

/// Interactive Dashboard Onboarding Card matching Section 6 & Zoho Books specification.
/// Features Instagram-style segmented progress indicator, live PostgreSQL readiness checks,
/// manual overrides, and direct module navigation.
class DashboardOnboardingCard extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const DashboardOnboardingCard({super.key, this.onNavigate});

  @override
  State<DashboardOnboardingCard> createState() => _DashboardOnboardingCardState();
}

class _DashboardOnboardingCardState extends State<DashboardOnboardingCard> {
  int _activeStepIndex = 0;
  bool _isCollapsed = false;
  bool _isDismissed = false;
  bool _isManuallyMarkedAllCompleted = false;
  final Set<String> _manuallyCompletedSteps = {};
  bool _hydrated = false;

  static const List<OnboardingStepItem> _steps = [
    OnboardingStepItem(
      id: 'org_details',
      title: 'Add Organisation Details',
      description:
          "Add your organization's address, legal name, CR number, VAT tax details, and logo to Apex to auto-populate them when you create transactions. Also, add users to provide access to your employees and accountants.",
      primaryActionLabel: 'Add Address & Details',
      primaryTargetModule: 'settings',
      secondaryActionLabel: 'Invite User',
      secondaryTargetModule: 'members',
      icon: Icons.business_outlined,
    ),
    OnboardingStepItem(
      id: 'create_item',
      title: 'Create your first Item',
      description:
          'Add products and inventory items with barcodes, SKUs, sales pricing, cost tracking, and stock thresholds to sell via POS or include on commercial invoices.',
      primaryActionLabel: 'Add New Product',
      primaryTargetModule: 'inventory',
      secondaryActionLabel: 'View Inventory',
      secondaryTargetModule: 'inventory',
      icon: Icons.inventory_2_outlined,
    ),
    OnboardingStepItem(
      id: 'create_invoice',
      title: 'Create your first Invoice',
      description:
          'Generate professional B2B or B2C tax invoices adhering to Bahrain VAT standards. Apex automatically calculates taxes and creates balanced double-entry ledger entries upon finalization.',
      primaryActionLabel: 'Create First Invoice',
      primaryTargetModule: 'invoicing',
      secondaryActionLabel: 'Open POS Register',
      secondaryTargetModule: 'pos',
      icon: Icons.receipt_long_outlined,
    ),
    OnboardingStepItem(
      id: 'create_expenses',
      title: 'Create your first bill and expense',
      description:
          'Record vendor bills and operational business expenses with dedicated expense accounts (COGS, Rent, Utilities) to monitor cash burn and profit margins in real time.',
      primaryActionLabel: 'Record an Expense',
      primaryTargetModule: 'expenses',
      secondaryActionLabel: 'Add Purchase Bill',
      secondaryTargetModule: 'purchases',
      icon: Icons.payments_outlined,
    ),
    OnboardingStepItem(
      id: 'setup_banking',
      title: 'Set up banking and journals',
      description:
          'Link and audit cash registers, bank accounts, and custom Chart of Accounts ledgers to ensure flawless double-entry reconciliation across all financial transactions.',
      primaryActionLabel: 'Configure Banking',
      primaryTargetModule: 'banking',
      secondaryActionLabel: 'Chart of Accounts',
      secondaryTargetModule: 'chart_of_accounts',
      icon: Icons.account_balance_outlined,
    ),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hydrated) {
      _hydrated = true;
      _loadPersistence();
    }
  }

  Future<void> _loadPersistence() async {
    try {
      final tokenStore = ApexScope.of(context).authService.tokenStore;
      final dismissed = await tokenStore.readOnboardingDismissed();
      final allCompleted = await tokenStore.readOnboardingCompleted();
      final manualSteps = await tokenStore.readOnboardingManualSteps();
      if (mounted) {
        setState(() {
          _isDismissed = dismissed;
          _isManuallyMarkedAllCompleted = allCompleted;
          _manuallyCompletedSteps.addAll(manualSteps);
        });
      }
    } catch (_) {}
  }

  Future<void> _persistState() async {
    try {
      final tokenStore = ApexScope.of(context).authService.tokenStore;
      await tokenStore.saveOnboardingDismissed(_isDismissed);
      await tokenStore.saveOnboardingCompleted(_isManuallyMarkedAllCompleted);
      await tokenStore.saveOnboardingManualSteps(_manuallyCompletedSteps.toList());
    } catch (_) {}
  }

  bool _isStepCompleted(String stepId) {
    if (_isManuallyMarkedAllCompleted) return true;
    if (_manuallyCompletedSteps.contains(stepId)) return true;

    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final auth = scope.authService;
    final company = auth.currentCompany;

    switch (stepId) {
      case 'org_details':
        return company != null &&
            company.name.trim().isNotEmpty &&
            (company.crNumber.trim().isNotEmpty ||
                company.vatNumber.trim().isNotEmpty ||
                company.address.trim().isNotEmpty ||
                company.phone.trim().isNotEmpty);
      case 'create_item':
        return store.products.isNotEmpty;
      case 'create_invoice':
        return store.invoices.isNotEmpty || store.posSales.isNotEmpty;
      case 'create_expenses':
        return store.expenses.isNotEmpty || store.purchaseBills.isNotEmpty;
      case 'setup_banking':
        return store.chartOfAccounts.isNotEmpty;
      default:
        return false;
    }
  }

  String _getStepStatusNote(String stepId) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final auth = scope.authService;
    final company = auth.currentCompany;

    switch (stepId) {
      case 'org_details':
        final hasTax = company != null &&
            (company.crNumber.trim().isNotEmpty || company.vatNumber.trim().isNotEmpty);
        if (hasTax) {
          return "Great! You've added company legal and tax details.";
        }
        return "Complete your business address, CR, and tax details to auto-populate invoices.";
      case 'create_item':
        if (store.products.isNotEmpty) {
          return "Great! You have ${store.products.length} product(s) in your catalog.";
        }
        return "No products found. Add your inventory items to start selling.";
      case 'create_invoice':
        final totalInv = store.invoices.length;
        if (totalInv > 0 || store.posSales.isNotEmpty) {
          return "Great! Invoices and sales activity are actively recorded.";
        }
        return "Generate your first customer invoice or issue sales via POS.";
      case 'create_expenses':
        final expCount = store.expenses.length + store.purchaseBills.length;
        if (expCount > 0) {
          return "Great! $expCount expense and purchase bill record(s) logged.";
        }
        return "Record operating costs or vendor purchases to keep margins accurate.";
      case 'setup_banking':
        if (store.chartOfAccounts.isNotEmpty) {
          return "Great! ${store.chartOfAccounts.length} Chart of Accounts ledger accounts configured.";
        }
        return "Review active banking ledgers and cash registers.";
      default:
        return "";
    }
  }

  void _toggleStepManualCompletion(String stepId) {
    setState(() {
      if (_manuallyCompletedSteps.contains(stepId)) {
        _manuallyCompletedSteps.remove(stepId);
      } else {
        _manuallyCompletedSteps.add(stepId);
      }
    });
    _persistState();
  }

  void _toggleAllCompleted() {
    setState(() {
      _isManuallyMarkedAllCompleted = !_isManuallyMarkedAllCompleted;
      if (!_isManuallyMarkedAllCompleted) {
        _manuallyCompletedSteps.clear();
      }
    });
    _persistState();
  }

  void _showOverviewDialog() {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        backgroundColor: AppColors.surface,
        child: Container(
          width: 540,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.play_circle_outline, color: AppColors.primaryAccent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Overview of Apex Financial OS', style: AppTypography.sectionHeading),
                        const SizedBox(height: 2),
                        Text('High-integrity accounting and POS made effortless.', style: AppTypography.metadata),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const Divider(height: 24, color: AppColors.borderSubtle),
              _buildFeatureOverviewRow(
                icon: Icons.dashboard_outlined,
                title: 'Live Executive Metrics',
                subtitle: 'Real-time revenue, COGS, net profit, and receivables derived straight from PostgreSQL.',
              ),
              const SizedBox(height: 12),
              _buildFeatureOverviewRow(
                icon: Icons.receipt_long_outlined,
                title: 'Bahrain VAT & Invoicing',
                subtitle: 'Compliant tax invoices with QR codes, itemized VAT rates, and instant PDF printing.',
              ),
              const SizedBox(height: 12),
              _buildFeatureOverviewRow(
                icon: Icons.point_of_sale_outlined,
                title: 'High-Speed Point of Sale',
                subtitle: 'Barcode scanning, opening floats, offline sync, and ESC/POS thermal receipt printing.',
              ),
              const SizedBox(height: 12),
              _buildFeatureOverviewRow(
                icon: Icons.account_balance_outlined,
                title: 'Strict Double-Entry Ledger',
                subtitle: 'Balanced journal transactions ensure your balance sheet and income statement stay audit-ready.',
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      widget.onNavigate?.call('settings');
                    },
                    child: const Text('Operating Manual'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryAccent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Got it!'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeatureOverviewRow({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppColors.surfaceSubtle,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppColors.border),
          ),
          child: Icon(icon, size: 16, color: AppColors.primaryAccent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(subtitle, style: AppTypography.metadata.copyWith(color: AppColors.secondaryText)),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isDismissed) {
      return Container(
        margin: const EdgeInsets.only(bottom: 24),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(Icons.school_outlined, size: 18, color: AppColors.primaryAccent),
                const SizedBox(width: 10),
                Text("Setup Guide is hidden.", style: AppTypography.bodyMedium),
                const SizedBox(width: 8),
                Text("You can reopen the setup guide anytime.", style: AppTypography.metadata),
              ],
            ),
            TextButton.icon(
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: const Text('Reopen Setup Guide'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.primaryAccent,
                textStyle: AppTypography.buttonText,
              ),
              onPressed: () {
                setState(() => _isDismissed = false);
                _persistState();
              },
            ),
          ],
        ),
      );
    }

    // Compute progress
    int completedCount = 0;
    for (final s in _steps) {
      if (_isStepCompleted(s.id)) completedCount++;
    }
    final double completionFraction = _steps.isEmpty ? 0.0 : (completedCount / _steps.length);
    final int completionPercentage = (completionFraction * 100).round();
    final bool isAllFinished = completedCount == _steps.length;

    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Welcome Banner & Overview link
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text('Welcome to Apex', style: AppTypography.sectionHeading.copyWith(fontSize: 20)),
                    InkWell(
                      onTap: _showOverviewDialog,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.play_circle_outline, size: 16, color: AppColors.primaryAccent),
                            const SizedBox(width: 4),
                            Text(
                              'Overview of Apex',
                              style: AppTypography.metadata.copyWith(
                                color: AppColors.primaryAccent,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: _isCollapsed ? 'Expand setup guide' : 'Minimize setup guide',
                    icon: Icon(_isCollapsed ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up, size: 20),
                    onPressed: () => setState(() => _isCollapsed = !_isCollapsed),
                  ),
                  IconButton(
                    tooltip: 'Dismiss from dashboard',
                    icon: const Icon(Icons.close, size: 18, color: AppColors.mutedText),
                    onPressed: () {
                      setState(() => _isDismissed = true);
                      _persistState();
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'The easy-to-use financial OS & POS that you can set up in no time!',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: 14),

          // Main Onboarding Placeholder Card
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Card Header Row: "Let's get you up and running", "Mark as Completed", and Instagram-style progress bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final bool isCompact = constraints.maxWidth < 750;

                      final titleAndAction = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text("Let's get you up and running", style: AppTypography.cardHeading.copyWith(fontSize: 16)),
                          const SizedBox(width: 12),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _isManuallyMarkedAllCompleted || isAllFinished
                                  ? AppColors.success
                                  : AppColors.primaryAccent,
                              side: BorderSide(
                                color: _isManuallyMarkedAllCompleted || isAllFinished
                                    ? AppColors.successBorder
                                    : AppColors.primaryAccent.withValues(alpha: 0.35),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                            ),
                            onPressed: _toggleAllCompleted,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isManuallyMarkedAllCompleted || isAllFinished)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Icon(Icons.check, size: 14, color: AppColors.success),
                                  ),
                                Text(
                                  _isManuallyMarkedAllCompleted || isAllFinished
                                      ? 'Completed'
                                      : 'Mark as Completed',
                                  style: AppTypography.metadata.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: _isManuallyMarkedAllCompleted || isAllFinished
                                        ? AppColors.success
                                        : AppColors.primaryAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );

                      final progressWidget = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 140,
                            child: InstagramProgressBar(
                              totalSegments: _steps.length,
                              completedSegments: completedCount,
                              activeSegment: _activeStepIndex,
                              activeColor: isAllFinished ? AppColors.success : AppColors.primaryAccent,
                              height: 6,
                              gap: 4,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '$completionPercentage% Completed',
                            style: AppTypography.metadata.copyWith(
                              fontWeight: FontWeight.w700,
                              color: isAllFinished ? AppColors.success : AppColors.primaryAccent,
                            ),
                          ),
                        ],
                      );

                      if (isCompact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            titleAndAction,
                            const SizedBox(height: 12),
                            progressWidget,
                          ],
                        );
                      }

                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          titleAndAction,
                          progressWidget,
                        ],
                      );
                    },
                  ),
                ),

                if (!_isCollapsed) ...[
                  const Divider(height: 1, color: AppColors.border),

                  // Two-Column Content: Left Step Navigator & Right Step Detail View
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final bool isNarrow = constraints.maxWidth < 820;

                      if (isNarrow) {
                        // Stacked layout on smaller screens
                        return Column(
                          children: [
                            _buildStepsList(isVertical: false),
                            const Divider(height: 1, color: AppColors.border),
                            _buildStepDetailsPane(_steps[_activeStepIndex]),
                          ],
                        );
                      }

                      // Split 2-column layout matching reference screenshot
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Left Column (Steps List)
                            SizedBox(
                              width: 310,
                              child: _buildStepsList(isVertical: true),
                            ),

                            // Vertical Divider
                            const VerticalDivider(width: 1, thickness: 1, color: AppColors.border),

                            // Right Column (Step Details & Direct Actions)
                            Expanded(
                              child: _buildStepDetailsPane(_steps[_activeStepIndex]),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the steps list with checkmarks and active indicator.
  Widget _buildStepsList({required bool isVertical}) {
    final children = List.generate(_steps.length, (index) {
      final step = _steps[index];
      final bool isSelected = index == _activeStepIndex;
      final bool isDone = _isStepCompleted(step.id);

      return InkWell(
        onTap: () => setState(() => _activeStepIndex = index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.surfaceSubtle : Colors.transparent,
            border: Border(
              left: BorderSide(
                color: isSelected ? AppColors.primaryAccent : Colors.transparent,
                width: 3,
              ),
              bottom: isVertical
                  ? (index < _steps.length - 1
                      ? const BorderSide(color: AppColors.borderSubtle, width: 1)
                      : BorderSide.none)
                  : BorderSide.none,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDone ? AppColors.successLight : AppColors.surfaceSubtle,
                  border: Border.all(
                    color: isDone ? AppColors.successBorder : AppColors.border,
                    width: 1.5,
                  ),
                ),
                child: Center(
                  child: isDone
                      ? const Icon(Icons.check, size: 14, color: AppColors.success)
                      : Text(
                          '${index + 1}',
                          style: AppTypography.metadata.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: AppColors.mutedText,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  step.title,
                  style: AppTypography.bodyMedium.copyWith(
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected ? AppColors.primaryAccent : AppColors.primaryText,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    });

    if (!isVertical) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: children),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  /// Builds the right detail pane for the selected step.
  Widget _buildStepDetailsPane(OnboardingStepItem step) {
    final bool isDone = _isStepCompleted(step.id);
    final String statusNote = _getStepStatusNote(step.id);

    return Container(
      padding: const EdgeInsets.all(24),
      color: AppColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      step.title,
                      style: AppTypography.sectionHeading.copyWith(fontSize: 17),
                    ),
                  ),
                  StatusBadge(
                    label: isDone ? 'Done' : 'Pending',
                    variant: isDone ? BadgeVariant.success : BadgeVariant.neutral,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                step.description,
                style: AppTypography.body.copyWith(color: AppColors.secondaryText, height: 1.5),
              ),
              const SizedBox(height: 18),

              // Dynamic Status Note Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isDone ? AppColors.successLight : AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isDone ? AppColors.successBorder : AppColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isDone ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                      size: 18,
                      color: isDone ? AppColors.success : AppColors.primaryAccent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        statusNote,
                        style: AppTypography.bodyMedium.copyWith(
                          fontSize: 12.5,
                          color: isDone ? AppColors.success : AppColors.secondaryText,
                          fontWeight: isDone ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Action Buttons matching reference layout
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Primary Action Button
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                icon: const Icon(Icons.arrow_forward, size: 16),
                label: Text(step.primaryActionLabel, style: AppTypography.buttonText.copyWith(color: Colors.white)),
                onPressed: () => widget.onNavigate?.call(step.primaryTargetModule),
              ),

              // Secondary Action Button
              if (step.secondaryActionLabel != null && step.secondaryTargetModule != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryAccent,
                    side: const BorderSide(color: AppColors.border),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  ),
                  icon: const Icon(Icons.launch_outlined, size: 15),
                  label: Text(step.secondaryActionLabel!, style: AppTypography.buttonText),
                  onPressed: () => widget.onNavigate?.call(step.secondaryTargetModule!),
                ),

              // Manual Step Toggle
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: isDone ? AppColors.mutedText : AppColors.success,
                  textStyle: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                ),
                icon: Icon(
                  isDone ? Icons.undo_outlined : Icons.check_circle_outline,
                  size: 16,
                ),
                label: Text(isDone ? 'Mark as Pending' : 'Mark as Done'),
                onPressed: () => _toggleStepManualCompletion(step.id),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
