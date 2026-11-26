import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/app_config.dart';
import '../services/apex_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Non-dismissible Terms of Service Acceptance Modal.
/// Enforces clickwrap agreement before allowing user access to POS, Invoices, and Accounting.
class TermsOfServiceModal extends StatefulWidget {
  final VoidCallback onAccepted;

  const TermsOfServiceModal({super.key, required this.onAccepted});

  @override
  State<TermsOfServiceModal> createState() => _TermsOfServiceModalState();
}

class _TermsOfServiceModalState extends State<TermsOfServiceModal> {
  bool _hasAgreed = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: AppColors.surface,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 580, maxHeight: 640),
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Center(
                      child: Icon(Icons.gavel_rounded, color: Colors.white, size: 20),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Apex Terms of Service', style: AppTypography.sectionHeading.copyWith(fontSize: 18)),
                        const SizedBox(height: 2),
                        Text(
                          'Commercial SaaS Agreement • Version ${AppConfig.defaultAppVersion} (Bahrain Jurisdiction)',
                          style: AppTypography.metadata.copyWith(color: AppColors.secondaryText),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'v${AppConfig.defaultAppVersion}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryAccent,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 14),

              // Scrollable Legal Notice Body
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.primaryBackground,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('1. Commercial Data Ownership & Privacy', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
                        const SizedBox(height: 4),
                        Text(
                          'You retain full legal ownership of all business transactions, customer data, inventory records, and financial ledger lines entered into Apex. Apex processes this data strictly as a Data Processor under Bahrain Personal Data Protection Law (Law No. 30 of 2018 - PDPL).',
                          style: AppTypography.bodySecondary.copyWith(fontSize: 12.5),
                        ),
                        const SizedBox(height: 12),

                        Text('2. Electronic Records & Legal Validity', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
                        const SizedBox(height: 4),
                        Text(
                          'All electronic invoices, receipt vouchers, digital records, and clickwrap acceptance events generated within Apex constitute legally valid electronic transactions pursuant to Bahrain Legislative Decree No. 54 of 2018.',
                          style: AppTypography.bodySecondary.copyWith(fontSize: 12.5),
                        ),
                        const SizedBox(height: 12),

                        Text('3. Bahrain NBR Statutory 10-Year Record Retention', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
                        const SizedBox(height: 4),
                        Text(
                          'In strict compliance with Bahrain National Bureau for Revenue (NBR) standards, all posted commercial tax invoices, credit notes, and double-entry journals are immutably retained for a mandatory 10-year period (15 years for real estate). Posted accounting entries cannot be deleted and must be corrected through reversing entries.',
                          style: AppTypography.bodySecondary.copyWith(fontSize: 12.5),
                        ),
                        const SizedBox(height: 12),

                        Text('4. Local-First Operation & Cloud Backup Replication', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
                        const SizedBox(height: 4),
                        Text(
                          'Apex operates as a local-first software where daily operations execute against your local workstation SQLite engine in 0ms. Transactions queue securely and replicate to the cloud cluster during scheduled hourly intervals or on-demand backup triggers.',
                          style: AppTypography.bodySecondary.copyWith(fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 16),

              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(color: AppColors.danger, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),

              // Agreement Checkbox
              InkWell(
                onTap: _isSubmitting ? null : () => setState(() => _hasAgreed = !_hasAgreed),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _hasAgreed,
                        activeColor: AppColors.primaryAccent,
                        onChanged: _isSubmitting ? null : (v) => setState(() => _hasAgreed = v ?? false),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'I confirm that I am an authorized representative of my company and agree to the Apex Terms of Service and Privacy Policy.',
                          style: AppTypography.bodyMedium.copyWith(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Action Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _isSubmitting
                        ? null
                        : () async {
                            final auth = ApexScope.of(context).authService;
                            await auth.logout();
                          },
                    child: Text('Decline & Sign Out', style: TextStyle(color: AppColors.mutedText, fontSize: 12.5)),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryAccent,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 13),
                    ),
                    onPressed: !_hasAgreed || _isSubmitting
                        ? null
                        : () async {
                            setState(() {
                              _isSubmitting = true;
                              _errorMessage = null;
                            });

                            final auth = ApexScope.of(context).authService;
                            final res = await auth.acceptTerms();

                            if (!mounted) return;
                            if (res['success'] == true) {
                              widget.onAccepted();
                            } else {
                              setState(() {
                                _isSubmitting = false;
                                _errorMessage = res['error']?.toString() ?? res['message']?.toString() ?? 'Failed to record acceptance. Please try again.';
                              });
                            }
                          },
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Accept & Continue', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
