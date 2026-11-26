import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/apex_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Non-dismissible Terms of Service & Privacy Policy clickwrap acceptance screen.
/// Mandated for all commercial users operating under Bahrain statutory law.
class TermsAcceptanceModal extends StatefulWidget {
  const TermsAcceptanceModal({super.key});

  @override
  State<TermsAcceptanceModal> createState() => _TermsAcceptanceModalState();
}

class _TermsAcceptanceModalState extends State<TermsAcceptanceModal> {
  bool _hasAgreed = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  Future<void> _handleAccept() async {
    if (!_hasAgreed || _isSubmitting) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final authService = ApexScope.of(context).authService;
    try {
      final res = await authService.acceptTerms();
      if (res['success'] != true) {
        setState(() {
          _errorMessage = res['message']?.toString() ?? 'Failed to record acceptance. Please try again.';
          _isSubmitting = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Network error: $e';
        _isSubmitting = false;
      });
    }
  }

  Future<void> _handleDecline() async {
    final authService = ApexScope.of(context).authService;
    await authService.logout();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A), // Deep Slate background
        body: Center(
          child: Container(
            width: 720,
            constraints: const BoxConstraints(maxHeight: 760),
            margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Header Bar
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1E293B),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: const Icon(Icons.change_history, size: 22, color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    'Terms of Service & Privacy Policy',
                                    style: AppTypography.pageHeading.copyWith(
                                      color: Colors.white,
                                      fontSize: 18,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryAccent.withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: AppColors.primaryAccent),
                                  ),
                                  child: Text(
                                    'v${AppConfig.defaultAppVersion}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Governing Jurisdiction: Kingdom of Bahrain • Effective 25 Nov 2026',
                              style: AppTypography.metadata.copyWith(
                                color: const Color(0xFF94A3B8),
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. Statutory Compliance Banner
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
                  color: const Color(0xFFF8FAFC),
                  child: Row(
                    children: [
                      const Icon(Icons.gavel_outlined, size: 16, color: Color(0xFF475569)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Executed under Bahrain Decree-Law No. 54/2018 (Electronic Transactions) & Law No. 30/2018 (PDPL).',
                          style: AppTypography.metadata.copyWith(
                            color: const Color(0xFF475569),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.border),

                // 3. Scrollable Legal Agreement Content
                Expanded(
                  child: Scrollbar(
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSection(
                            '1. Acceptance & Authority to Bind Entity',
                            'By operating Apex, you confirm that you possess full legal authority to bind your commercial entity (W.L.L., B.S.C., or Individual Establishment registered with the Bahrain Ministry of Industry & Commerce). Your electronic agreement is legally valid and binding under Decree-Law No. 54 of 2018.',
                          ),
                          _buildSection(
                            '2. 100% Customer Data Ownership & Multi-Tenant Isolation',
                            'You retain complete ownership of all products, transactions, customer records, and financial ledger data. Apex guarantees strict multi-tenant boundary isolation: your company\'s data is segregated and inaccessible by any other subscriber or unauthorized party.',
                          ),
                          _buildSection(
                            '3. Statutory NBR VAT & 10-Year Record Retention',
                            'In compliance with the Kingdom of Bahrain National Bureau for Revenue (NBR) regulations, all posted tax invoices, receipts, and general ledger journal entries are subject to an immutable statutory 10-year retention rule. Posted accounting entries cannot be silently deleted and must be corrected via formal Credit Notes or adjusting journals.',
                          ),
                          _buildSection(
                            '4. Authentication, TOTP MFA & Role-Based Attribution',
                            'All transactional actions, sales voids, inventory adjustments, and manual journal edits are permanently logged to your authenticated user account in the tamper-proof audit trail. Account holders with administrative privileges are required to maintain active Multi-Factor Authentication.',
                          ),
                          _buildSection(
                            '5. Local-First Reliability & Scheduled Cloud Backup',
                            'Apex operates as a 100% local-first system. All daily cashier checkout, inventory lookups, and invoice drafting occur with 0ms latency on your local device. Encrypted cloud synchronization and backup snapshots run automatically on a scheduled hourly interval.',
                          ),
                          _buildSection(
                            '6. Personal Data Protection (Bahrain PDPL Law No. 30 of 2018)',
                            'You act as the Data Controller regarding personal details of your customers and staff. Apex acts strictly as Data Processor, processing information solely to provide POS, accounting, and reporting services under industry-standard encryption.',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const Divider(height: 1, color: AppColors.border),

                // 4. Agreement Checkbox & Footer Actions
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
                  color: AppColors.surfaceSubtle,
                  child: Column(
                    children: [
                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: AppColors.danger.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.danger),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, size: 16, color: AppColors.danger),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: AppTypography.metadata.copyWith(color: AppColors.danger),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      Row(
                        children: [
                          Checkbox(
                            value: _hasAgreed,
                            activeColor: AppColors.primaryAccent,
                            onChanged: _isSubmitting
                                ? null
                                : (val) => setState(() => _hasAgreed = val ?? false),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: GestureDetector(
                              onTap: _isSubmitting
                                  ? null
                                  : () => setState(() => _hasAgreed = !_hasAgreed),
                              child: Text(
                                'I have read, understood, and agree to the Apex Terms of Service and Privacy Policy on behalf of my business.',
                                style: AppTypography.metadata.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primaryText,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          OutlinedButton(
                            onPressed: _isSubmitting ? null : _handleDecline,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.danger,
                              side: const BorderSide(color: AppColors.border),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            ),
                            child: const Text('Decline & Sign Out'),
                          ),
                          ElevatedButton(
                            onPressed: (!_hasAgreed || _isSubmitting) ? null : _handleAccept,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primaryAccent,
                              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                            ),
                            child: _isSubmitting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Text('Agree & Enter Workspace'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSection(String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTypography.sectionHeading.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppColors.primaryText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: AppTypography.body.copyWith(
              fontSize: 12.5,
              height: 1.5,
              color: AppColors.secondaryText,
            ),
          ),
        ],
      ),
    );
  }
}
