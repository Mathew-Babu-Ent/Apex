import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../auth/auth_screen.dart';

class LandingScreen extends StatefulWidget {
  final VoidCallback? onEnterApp;

  const LandingScreen({super.key, this.onEnterApp});

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  final ScrollController _scrollController = ScrollController();
  int _activeShowcaseTab = 0;

  void _enterMainApp() {
    if (widget.onEnterApp != null) {
      widget.onEnterApp!();
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
    }
  }

  void _navigateToAuth({bool isSignUp = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AuthScreen(
          initialIsSignUp: isSignUp,
          onAuthSuccess: () {
            _enterMainApp();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          children: [
            // 1. Navigation Header
            _buildNavBar(),

            // 2. Hero Section
            _buildHeroSection(),

            // 3. Trust / GCC Badges Bar
            _buildTrustBar(),

            // 4. Core Capabilities (Square-inspired Feature Grid)
            _buildFeatureGrid(),

            // 5. Interactive Product Showcase
            _buildProductShowcase(),

            // 6. Pricing Plans
            _buildPricingSection(),

            // 7. Frequently Asked Questions
            _buildFaqSection(),

            // 8. Call to Action Banner
            _buildCtaBanner(),

            // 9. Footer
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  // Modern Square-style Header (Adaptive & Overflow-proof)
  Widget _buildNavBar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isCompact = constraints.maxWidth < 960;
        final bool isMobile = constraints.maxWidth < 600;

        return Container(
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 36, vertical: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          ),
          child: Row(
            children: [
              // Brand Logo
              InkWell(
                onTap: _enterMainApp,
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.primaryAccent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Center(
                        child: Text('A', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 18)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'APEX',
                      style: AppTypography.pageHeading.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.5,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              ),

              if (!isCompact) ...[
                const SizedBox(width: 32),
                Expanded(
                  child: Row(
                    children: [
                      _navLink('Products'),
                      const SizedBox(width: 20),
                      _navLink('Solutions'),
                      const SizedBox(width: 20),
                      _navLink('Pricing'),
                      const SizedBox(width: 20),
                      _navLink('Tax Compliance'),
                    ],
                  ),
                ),
              ] else
                const Spacer(),

              // Quick Enter Live App / Demo Button (Always available)
              ElevatedButton.icon(
                onPressed: _enterMainApp,
                icon: const Icon(Icons.rocket_launch, size: 15),
                label: const Text('Open App', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(width: 8),

              // Actions
              TextButton(
                onPressed: () => _navigateToAuth(isSignUp: false),
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                child: Text('Sign In', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: const Color(0xFF0F172A))),
              ),
              if (!isMobile) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => _navigateToAuth(isSignUp: true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0F172A),
                    side: const BorderSide(color: Color(0xFF0F172A), width: 1.2),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('Sign Up', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _navLink(String title) {
    return InkWell(
      onTap: () {},
      child: Text(
        title,
        style: AppTypography.bodyMedium.copyWith(
          color: Colors.grey.shade700,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  // Hero Section
  Widget _buildHeroSection() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 56),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.grey.shade50],
        ),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.primaryAccentLight,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.primaryAccent.withValues(alpha: 0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.verified, size: 16, color: AppColors.primaryAccent),
                const SizedBox(width: 8),
                Text(
                  'Tailored for Commercial Entities & Growing SMEs',
                  style: AppTypography.metadata.copyWith(
                    color: AppColors.primaryAccent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Power Your Entire Business\nFrom Point of Sale to Balance Sheet',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 44,
              height: 1.15,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0F172A),
              letterSpacing: -1,
            ),
          ),
          const SizedBox(height: 18),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Text(
              'The integrated financial operating system combining high-speed POS checkout, multi-tenancy, moving average inventory valuation, and standard 10% VAT compliance in one seamless platform.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                height: 1.5,
                color: Colors.grey.shade600,
              ),
            ),
          ),
          const SizedBox(height: 32),
          // Action Buttons wrapped in Wrap to prevent 17px overflow on resizing
          Wrap(
            spacing: 16,
            runSpacing: 14,
            alignment: WrapAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: () => _navigateToAuth(isSignUp: true),
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                label: const Text('Start Free 30-Day Trial', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _enterMainApp,
                icon: const Icon(Icons.laptop_chromebook, size: 18, color: Color(0xFF0F172A)),
                label: const Text('Launch Interactive App Demo', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                  side: BorderSide(color: Colors.grey.shade300, width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 52),

          // Dashboard Illustration Mockup
          Container(
            constraints: const BoxConstraints(maxWidth: 1060),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey.shade200, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 40,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                color: AppColors.primaryBackground,
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    // Top App Bar Simulator
                    Row(
                      children: [
                        Container(width: 12, height: 12, decoration: const BoxDecoration(color: Color(0xFFEF4444), shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Container(width: 12, height: 12, decoration: const BoxDecoration(color: Color(0xFFF59E0B), shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Container(width: 12, height: 12, decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle)),
                        const SizedBox(width: 24),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                          child: const Text('https://app.apex.bh/pos-checkout', style: TextStyle(fontSize: 12, color: Colors.grey)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    // Inner Split Preview (Responsive LayoutBuilder prevents any resize overflow)
                    LayoutBuilder(
                      builder: (context, mockupConstraints) {
                        final bool isStacked = mockupConstraints.maxWidth < 680;

                        final chartPanel = Container(
                          height: 240,
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Flexible(child: Text('Net Profit & Revenue Trend', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15), overflow: TextOverflow.ellipsis)),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(color: AppColors.successLight, borderRadius: BorderRadius.circular(4)),
                                    child: const Text('+24.8% This Month', style: TextStyle(color: AppColors.success, fontWeight: FontWeight.bold, fontSize: 11)),
                                  ),
                                ],
                              ),
                              const Spacer(),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  _barSim(height: 60, label: 'Sun'),
                                  _barSim(height: 90, label: 'Mon'),
                                  _barSim(height: 140, label: 'Tue'),
                                  _barSim(height: 110, label: 'Wed'),
                                  _barSim(height: 180, label: 'Thu', isAccent: true),
                                  _barSim(height: 80, label: 'Fri'),
                                  _barSim(height: 150, label: 'Sat'),
                                ],
                              ),
                            ],
                          ),
                        );

                        final metricsPanel = Container(
                          height: 240,
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Real-Time Cash Drawer', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                              const SizedBox(height: 12),
                              _metricRow('Bank Balance', '1,420.500 BHD'),
                              const Divider(height: 16),
                              _metricRow('Cash on Hand', '310.250 BHD'),
                              const Divider(height: 16),
                              _metricRow('VAT Output (10%)', '173.075 BHD'),
                              const Spacer(),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(color: AppColors.primaryAccentLight, borderRadius: BorderRadius.circular(6)),
                                child: const Center(
                                  child: Text('Trial Balance: Debits == Credits (Balanced)', style: TextStyle(color: AppColors.primaryAccent, fontWeight: FontWeight.w600, fontSize: 11)),
                                ),
                              ),
                            ],
                          ),
                        );

                        if (isStacked) {
                          return Column(
                            children: [
                              chartPanel,
                              const SizedBox(height: 16),
                              metricsPanel,
                            ],
                          );
                        }

                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: chartPanel),
                            const SizedBox(width: 16),
                            Expanded(flex: 2, child: metricsPanel),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _barSim({required double height, required String label, bool isAccent = false}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 32,
          height: height,
          decoration: BoxDecoration(
            color: isAccent ? AppColors.primaryAccent : const Color(0xFFCBD5E1),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      ],
    );
  }

  Widget _metricRow(String title, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: const TextStyle(fontSize: 13, color: Colors.grey)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
      ],
    );
  }

  // Trust Bar
  Widget _buildTrustBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 40),
      color: Colors.white,
      child: Column(
        children: [
          Text('ENGINEERED FOR ENTERPRISE FINANCIAL COMPLIANCE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.4, color: Colors.grey.shade500)),
          const SizedBox(height: 18),
          Wrap(
            spacing: 40,
            runSpacing: 16,
            alignment: WrapAlignment.center,
            children: [
              _trustItem(Icons.currency_exchange, 'BHD 3-Decimal Precision Math'),
              _trustItem(Icons.receipt_long, '10% Standard VAT Calculation'),
              _trustItem(Icons.qr_code_2, 'Integrated QR & Card Payments'),
              _trustItem(Icons.shield_outlined, 'Double-Entry Deferred Trigger'),
              _trustItem(Icons.security, 'Hierarchical Role-Based Access'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _trustItem(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: AppColors.primaryAccent),
        const SizedBox(width: 8),
        Text(text, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF334155))),
      ],
    );
  }

  // Feature Grid
  Widget _buildFeatureGrid() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 72),
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          const Text('All-in-One Capabilities', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          Text('Everything you need to manage front-line retail, warehouse stock, and corporate books.', style: TextStyle(fontSize: 16, color: Colors.grey.shade600)),
          const SizedBox(height: 48),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Wrap(
              spacing: 24,
              runSpacing: 24,
              children: [
                _featureCard(
                  icon: Icons.point_of_sale_outlined,
                  title: 'Lightning Point of Sale',
                  desc: 'Split tender across Cash and BenefitPay, instant barcode scan lookups, and drawer cash reconciliation.',
                ),
                _featureCard(
                  icon: Icons.account_balance_outlined,
                  title: 'Real Double-Entry Accounting',
                  desc: 'Full Chart of Accounts, immutable reversing entries, and automatic ledger posting on every checkout.',
                ),
                _featureCard(
                  icon: Icons.inventory_2_outlined,
                  title: 'AVCO Inventory Valuation',
                  desc: 'Automatic moving weighted average cost tracking upon vendor receipt, waste logging, and reorder alerts.',
                ),
                _featureCard(
                  icon: Icons.receipt_long_outlined,
                  title: 'Commercial Invoicing',
                  desc: 'Issue gapless B2B tax invoices with CR and VAT numbers, customizable logos, and Accounts Receivable tracking.',
                ),
                _featureCard(
                  icon: Icons.groups_outlined,
                  title: 'Hierarchical Role Permissions',
                  desc: 'Custom colors, hierarchy priorities, and JIT expiring access for external accountants and temporary contractors.',
                ),
                _featureCard(
                  icon: Icons.speed_rounded,
                  title: 'Executive Owner Dashboard',
                  desc: 'Real-time Net Profit, liquidity balances, top-selling items, and payment method analytics in under 15ms.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _featureCard({required IconData icon, required String title, required String desc}) {
    return Container(
      width: 340,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.primaryAccentLight,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: AppColors.primaryAccent, size: 24),
          ),
          const SizedBox(height: 20),
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 10),
          Text(desc, style: TextStyle(fontSize: 14, height: 1.5, color: Colors.grey.shade600)),
        ],
      ),
    );
  }

  // Interactive Product Showcase
  Widget _buildProductShowcase() {
    final tabs = ['POS Register', 'Owner Dashboard', 'Inventory Ledger', 'Invoices & Receipts'];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 72),
      color: Colors.white,
      child: Column(
        children: [
          const Text('Designed for Daily Speed', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          Text('Explore the user-friendly interface optimized for cashiers, store managers, and business owners.', style: TextStyle(fontSize: 16, color: Colors.grey.shade600)),
          const SizedBox(height: 36),
          // Tab bar
          Wrap(
            spacing: 12,
            children: List.generate(tabs.length, (idx) {
              final isSel = _activeShowcaseTab == idx;
              return ChoiceChip(
                label: Text(tabs[idx], style: TextStyle(fontWeight: FontWeight.bold, color: isSel ? Colors.white : Colors.black87)),
                selected: isSel,
                selectedColor: const Color(0xFF0F172A),
                backgroundColor: Colors.grey.shade100,
                onSelected: (_) => setState(() => _activeShowcaseTab = idx),
              );
            }),
          ),
          const SizedBox(height: 36),
          Container(
            constraints: const BoxConstraints(maxWidth: 960),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Feature Highlights: ${tabs[_activeShowcaseTab]}',
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    const Icon(Icons.star_rounded, color: Colors.amber),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  _getShowcaseDescription(_activeShowcaseTab),
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 15, height: 1.6),
                ),
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  onPressed: () => _navigateToAuth(isSignUp: true),
                  icon: const Icon(Icons.rocket_launch, size: 16),
                  label: const Text('Try it Now in Browser'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _getShowcaseDescription(int tabIdx) {
    switch (tabIdx) {
      case 0:
        return 'The Point of Sale interface features 3 responsive view modes (Card Grid, Compact List, and Adaptive 5x5 Grid). It supports split cash/card tenders, automatically updates destination accounts (Cash or Bank), and prints bilingual Arabic/English receipts.';
      case 1:
        return 'The Owner Dashboard consolidates Profit & Loss, gross revenue, net profit margin, current cash on hand, bank account liquidity, top selling items, and payment splits in real-time.';
      case 2:
        return 'Track stock with Moving Weighted Average Cost (AVCO) recalculation upon every vendor bill receipt. Inspect vendor company names, phone numbers, and emails with one click on the movement log.';
      case 3:
      default:
        return 'Generate commercial tax invoices with sequential gapless numbering (INV-2026-xxxx), automatic Accounts Receivable posting, and multiple customizable invoice templates.';
    }
  }

  // Transparent Pricing Section
  Widget _buildPricingSection() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 72),
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          const Text('Transparent Pricing', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          Text('No hidden fees. Designed to scale with single shops and multi-chain enterprises.', style: TextStyle(fontSize: 16, color: Colors.grey.shade600)),
          const SizedBox(height: 48),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: _pricingCard(
                    title: 'Starter',
                    price: 'Free',
                    period: 'forever for 1 register',
                    features: ['1 POS Register Shift', 'Up to 200 Products', 'Standard Receipt Printing', 'Single User Access', 'Community Support'],
                    isPopular: false,
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: _pricingCard(
                    title: 'Professional',
                    price: '15.000 BHD',
                    period: 'per month',
                    features: ['Unlimited POS Registers', 'Unlimited Products & AVCO Stock', 'Commercial Invoicing & Tax Support', 'Custom Roles & Granular RBAC', 'Full Accounting & Reports', 'Priority Support'],
                    isPopular: true,
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: _pricingCard(
                    title: 'Enterprise',
                    price: 'Custom',
                    period: 'annual agreement',
                    features: ['Dedicated AWS / Local Database', 'Custom Thermal Network Printers', 'ERP & Custom Banking Integrations', 'Dedicated Account Manager', '24/7 SLA Guarantee'],
                    isPopular: false,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pricingCard({
    required String title,
    required String price,
    required String period,
    required List<String> features,
    required bool isPopular,
  }) {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isPopular ? AppColors.primaryAccent : Colors.grey.shade200, width: isPopular ? 2 : 1),
        boxShadow: isPopular
            ? [BoxShadow(color: AppColors.primaryAccent.withValues(alpha: 0.12), blurRadius: 24, offset: const Offset(0, 10))]
            : [],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isPopular)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(color: AppColors.primaryAccent, borderRadius: BorderRadius.circular(4)),
              child: const Text('MOST POPULAR', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
            ),
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(price, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
              const SizedBox(width: 6),
              Text(period, style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
            ],
          ),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 16),
          ...features.map((f) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
                  const SizedBox(width: 8),
                  Expanded(child: Text(f, style: const TextStyle(fontSize: 13, color: Color(0xFF334155)))),
                ],
              ),
            );
          }),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => _navigateToAuth(isSignUp: true),
              style: ElevatedButton.styleFrom(
                backgroundColor: isPopular ? AppColors.primaryAccent : const Color(0xFF0F172A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(isPopular ? 'Get Started Today' : 'Choose $title', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  // FAQ
  Widget _buildFaqSection() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 72),
      color: Colors.white,
      child: Column(
        children: [
          const Text('Frequently Asked Questions', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          const SizedBox(height: 36),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              children: [
                _faqItem('How does Apex handle tax compliance and standard invoice formatting?', 'Yes, Apex strictly implements the 10% standard VAT rate with 3-decimal currency calculations, itemized tax invoices, enterprise registration numbers, and permanent audit logs conforming to financial compliance standards.'),
                _faqItem('Can I use Apex on both Windows laptops and mobile tablets?', 'Yes. The desktop client runs natively on Windows with offline shift cache, while the Web and Flutter mobile editions provide instant on-the-go access for managers and cashiers.'),
                _faqItem('How does double-entry bookkeeping work in Apex?', 'Apex translates every point-of-sale checkout, vendor purchase, and refund into balanced journal entries in real time. Total debits must equal total credits, guaranteed by PostgreSQL deferred constraint triggers.'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _faqItem(String question, String answer) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: ExpansionTile(
        title: Text(question, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(answer, style: TextStyle(fontSize: 14, height: 1.5, color: Colors.grey.shade600)),
          ),
        ],
      ),
    );
  }

  // CTA Banner
  Widget _buildCtaBanner() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 40, vertical: 40),
      padding: const EdgeInsets.all(56),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          const Text(
            'Ready to Streamline Your Business?',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          const Text(
            'Join hundreds of retail shops, coffee bars, and wholesalers running on Apex.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 16),
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () => _navigateToAuth(isSignUp: true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryAccent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 18),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Create Free Account Now', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  // Footer
  Widget _buildFooter() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 48),
      color: Colors.white,
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: AppColors.primaryAccent, borderRadius: BorderRadius.circular(6)),
                    child: const Center(child: Text('A', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14))),
                  ),
                  const SizedBox(width: 8),
                  const Text('APEX Financial OS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
                ],
              ),
              Text('© 2026 Apex Business Solutions. All rights reserved.', style: TextStyle(color: Colors.grey.shade500, fontSize: 13)),
            ],
          ),
        ],
      ),
    );
  }
}
