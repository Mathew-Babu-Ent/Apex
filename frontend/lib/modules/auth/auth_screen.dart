import 'package:flutter/material.dart';

import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

enum _AuthMode { signIn, register, acceptInvite }

class AuthScreen extends StatefulWidget {
  final bool initialIsSignUp;
  final VoidCallback? onAuthSuccess;

  const AuthScreen({
    super.key,
    this.initialIsSignUp = false,
    this.onAuthSuccess,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  late _AuthMode _mode;
  bool _isSubmitting = false;
  bool _showServerSettings = false;
  String? _errorMessage;
  String? _selectedCompanyId;

  // Sign In Controllers (no prefilled demo passwords)
  final _loginEmailCtrl = TextEditingController();
  final _loginPassCtrl = TextEditingController();
  final _totpCtrl = TextEditingController();
  bool _obscureLoginPass = true;

  // Register Company Controllers
  final _companyNameCtrl = TextEditingController();
  final _crNumberCtrl = TextEditingController();
  final _vatNumberCtrl = TextEditingController();
  final _fullNameCtrl = TextEditingController();
  final _signUpEmailCtrl = TextEditingController();
  final _signUpPassCtrl = TextEditingController();
  bool _obscureSignUpPass = true;

  // Accept Invite Controllers
  final _inviteTokenCtrl = TextEditingController();
  final _inviteNameCtrl = TextEditingController();
  final _invitePassCtrl = TextEditingController();
  final _invitePhoneCtrl = TextEditingController();

  // Backend Server URL Controller
  final _serverUrlCtrl = TextEditingController();
  bool _urlInitialized = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialIsSignUp ? _AuthMode.register : _AuthMode.signIn;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_urlInitialized) {
      _urlInitialized = true;
      _serverUrlCtrl.text = ApexScope.of(context).apiClient.baseUrl;
    }
  }

  @override
  void dispose() {
    _loginEmailCtrl.dispose();
    _loginPassCtrl.dispose();
    _totpCtrl.dispose();
    _companyNameCtrl.dispose();
    _crNumberCtrl.dispose();
    _vatNumberCtrl.dispose();
    _fullNameCtrl.dispose();
    _signUpEmailCtrl.dispose();
    _signUpPassCtrl.dispose();
    _inviteTokenCtrl.dispose();
    _inviteNameCtrl.dispose();
    _invitePassCtrl.dispose();
    _invitePhoneCtrl.dispose();
    _serverUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitAuth() async {
    final scope = ApexScope.of(context);
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    if (_serverUrlCtrl.text.trim().isNotEmpty &&
        _serverUrlCtrl.text.trim() != scope.apiClient.baseUrl) {
      await scope.authService.setBackendUrl(_serverUrlCtrl.text.trim());
      await scope.updateService.checkForUpdates();
    }

    if (_mode == _AuthMode.signIn) {
      final res = await scope.authService.login(
        email: _loginEmailCtrl.text,
        password: _loginPassCtrl.text,
        companyId: _selectedCompanyId,
        totpCode: _totpCtrl.text,
      );
      if (!mounted) return;
      setState(() => _isSubmitting = false);

      if (res.requiresCompanySelection) {
        final firstId = scope.authService.pendingCompanies.isNotEmpty
            ? scope.authService.pendingCompanies.first.companyId
            : null;
        setState(() {
          _selectedCompanyId = firstId;
          _errorMessage = 'Select your target company workspace and click Sign In again.';
        });
        return;
      }

      if (!res.success) {
        setState(() => _errorMessage = res.error ?? 'Authentication failed.');
        return;
      }

      await scope.apexStore.refreshAll();
      if (!mounted) return;
      widget.onAuthSuccess?.call();
      return;
    }

    if (_mode == _AuthMode.register) {
      final res = await scope.authService.registerCompany(
        companyName: _companyNameCtrl.text,
        crNumber: _crNumberCtrl.text,
        vatNumber: _vatNumberCtrl.text,
        ownerFullName: _fullNameCtrl.text,
        ownerEmail: _signUpEmailCtrl.text,
        ownerPassword: _signUpPassCtrl.text,
      );
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      if (!res.success) {
        setState(() => _errorMessage = res.error ?? 'Company registration failed.');
        return;
      }
      await scope.apexStore.refreshAll();
      if (!mounted) return;
      widget.onAuthSuccess?.call();
      return;
    }

    // Accept Invitation
    final invRes = await scope.authService.acceptInvite(
      token: _inviteTokenCtrl.text,
      fullName: _inviteNameCtrl.text,
      password: _invitePassCtrl.text,
      phone: _invitePhoneCtrl.text,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (!invRes.success) {
      setState(() => _errorMessage = invRes.error ?? 'Could not accept invitation.');
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Invitation accepted! Please sign in with your email and password.'),
        backgroundColor: AppColors.success,
      ),
    );
    setState(() => _mode = _AuthMode.signIn);
  }

  @override
  Widget build(BuildContext context) {
    final scope = ApexScope.of(context);
    final pendingCompanies = scope.authService.pendingCompanies;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left Brand Panel
                    Expanded(
                      flex: 4,
                      child: Container(
                        padding: const EdgeInsets.all(36),
                        decoration: const BoxDecoration(
                          color: Color(0xFF0F172A),
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(16),
                            bottomLeft: Radius.circular(16),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryAccent,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Center(
                                    child: Text('A',
                                        style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 18)),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                const Text('APEX',
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.5)),
                              ],
                            ),
                            const SizedBox(height: 44),
                            const Text(
                              'The Financial Operating System for Modern Commerce.',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 26,
                                  fontWeight: FontWeight.bold,
                                  height: 1.3),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Unified Point of Sale, double-entry bookkeeping, AVCO inventory, and standard 10% Bahrain VAT compliance.',
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14, height: 1.5),
                            ),
                            const SizedBox(height: 32),
                            _featurePill(Icons.receipt_long, 'BHD 3-Decimal & 10% VAT Ready'),
                            const SizedBox(height: 12),
                            _featurePill(Icons.sync_alt, 'Live Fastify + PostgreSQL Ledger'),
                            const SizedBox(height: 12),
                            _featurePill(Icons.shield_outlined, 'TOTP MFA & Role-Based Permissions'),
                          ],
                        ),
                      ),
                    ),

                    // Right Auth Form Area
                    Expanded(
                      flex: 5,
                      child: Padding(
                        padding: const EdgeInsets.all(36),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Mode Tabs
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceSubtle,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  _tabButton('Sign In', _AuthMode.signIn),
                                  _tabButton('Register Business', _AuthMode.register),
                                  _tabButton('Accept Invite', _AuthMode.acceptInvite),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),

                            if (ApexScope.of(context).authService.sessionExpiredNotice != null)
                              Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 16),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                decoration: BoxDecoration(
                                  color: AppColors.danger.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.timer_off_outlined, color: AppColors.danger, size: 20),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        ApexScope.of(context).authService.sessionExpiredNotice!,
                                        style: const TextStyle(
                                          color: AppColors.danger,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                            if (_errorMessage != null)
                              Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 16),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.danger.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
                                ),
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(color: AppColors.danger, fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),

                            if (_mode == _AuthMode.signIn) ...[
                              Text('Welcome back', style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                              const SizedBox(height: 6),
                              Text('Sign in with your verified Apex credentials.', style: AppTypography.bodySecondary),
                              const SizedBox(height: 20),
                              TextField(
                                controller: _loginEmailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: const InputDecoration(
                                  labelText: 'Email Address *',
                                  prefixIcon: Icon(Icons.email_outlined, size: 20),
                                ),
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: _loginPassCtrl,
                                obscureText: _obscureLoginPass,
                                decoration: InputDecoration(
                                  labelText: 'Password *',
                                  prefixIcon: const Icon(Icons.lock_outline, size: 20),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscureLoginPass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                      size: 20,
                                    ),
                                    onPressed: () => setState(() => _obscureLoginPass = !_obscureLoginPass),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: _totpCtrl,
                                keyboardType: TextInputType.number,
                                maxLength: 6,
                                decoration: const InputDecoration(
                                  counterText: '',
                                  labelText: '6-Digit TOTP Code (if MFA enabled)',
                                  prefixIcon: Icon(Icons.key_outlined, size: 20),
                                ),
                              ),
                              if (pendingCompanies.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                DropdownButtonFormField<String>(
                                  initialValue: _selectedCompanyId,
                                  decoration: const InputDecoration(
                                    labelText: 'Select Company Workspace *',
                                    prefixIcon: Icon(Icons.apartment_outlined, size: 20),
                                  ),
                                  items: pendingCompanies
                                      .map((c) => DropdownMenuItem(
                                            value: c.companyId,
                                            child: Text(c.crNumber != null ? '${c.name} (${c.crNumber})' : c.name),
                                          ))
                                      .toList(),
                                  onChanged: (v) => setState(() => _selectedCompanyId = v),
                                ),
                              ],
                            ] else if (_mode == _AuthMode.register) ...[
                              Text('Register your company', style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                              const SizedBox(height: 6),
                              Text('Launch a live PostgreSQL tenant with Bahrain Chart of Accounts.', style: AppTypography.bodySecondary),
                              const SizedBox(height: 16),
                              TextField(
                                controller: _companyNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Company Trading Name *',
                                  prefixIcon: Icon(Icons.storefront_outlined, size: 20),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _crNumberCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Commercial Reg. (CR)',
                                        prefixIcon: Icon(Icons.badge_outlined, size: 20),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: _vatNumberCtrl,
                                      decoration: const InputDecoration(
                                        labelText: '10% VAT Account No.',
                                        prefixIcon: Icon(Icons.receipt_outlined, size: 20),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _fullNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Owner Full Name *',
                                  prefixIcon: Icon(Icons.person_outline, size: 20),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _signUpEmailCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Business Email *',
                                  prefixIcon: Icon(Icons.email_outlined, size: 20),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _signUpPassCtrl,
                                obscureText: _obscureSignUpPass,
                                decoration: InputDecoration(
                                  labelText: 'Password (min 8 characters) *',
                                  prefixIcon: const Icon(Icons.lock_outline, size: 20),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscureSignUpPass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                      size: 20,
                                    ),
                                    onPressed: () => setState(() => _obscureSignUpPass = !_obscureSignUpPass),
                                  ),
                                ),
                              ),
                            ] else ...[
                              Text('Accept Team Invitation', style: AppTypography.pageHeading.copyWith(fontSize: 22)),
                              const SizedBox(height: 6),
                              Text('Activate your invited workspace account with your invite token.', style: AppTypography.bodySecondary),
                              const SizedBox(height: 16),
                              TextField(
                                controller: _inviteTokenCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Invitation Token *',
                                  prefixIcon: Icon(Icons.confirmation_number_outlined, size: 20),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _inviteNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Your Full Name *',
                                  prefixIcon: Icon(Icons.person_outline, size: 20),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _invitePassCtrl,
                                obscureText: true,
                                decoration: const InputDecoration(
                                  labelText: 'Create Password (min 8 characters) *',
                                  prefixIcon: Icon(Icons.lock_outline, size: 20),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _invitePhoneCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Phone Number (optional)',
                                  prefixIcon: Icon(Icons.phone_outlined, size: 20),
                                ),
                              ),
                            ],

                            const SizedBox(height: 16),

                            // Optional Fastify Server Connection Override
                            InkWell(
                              onTap: () => setState(() => _showServerSettings = !_showServerSettings),
                              child: Row(
                                children: [
                                  Icon(
                                    _showServerSettings ? Icons.expand_less : Icons.dns_outlined,
                                    size: 16,
                                    color: AppColors.secondaryText,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Server URL (${scope.apiClient.baseUrl})',
                                      style: AppTypography.metadata.copyWith(color: AppColors.secondaryText),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_showServerSettings) ...[
                              const SizedBox(height: 10),
                              TextField(
                                controller: _serverUrlCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Apex Fastify API Base URL',
                                  prefixIcon: Icon(Icons.link, size: 18),
                                ),
                              ),
                            ],

                            const SizedBox(height: 20),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton(
                                onPressed: _isSubmitting ? null : _submitAuth,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primaryAccent,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                child: Text(
                                  _isSubmitting
                                      ? 'Connecting to Server...'
                                      : switch (_mode) {
                                          _AuthMode.signIn => 'Sign In to Apex Workspace',
                                          _AuthMode.register => 'Create Company & Launch Apex',
                                          _AuthMode.acceptInvite => 'Activate Invited Account',
                                        },
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabButton(String label, _AuthMode target) {
    final active = _mode == target;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() {
          _mode = target;
          _errorMessage = null;
        }),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            boxShadow: active
                ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 2))]
                : null,
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? AppColors.primaryAccent : AppColors.secondaryText,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _featurePill(IconData icon, String text) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
          child: Icon(icon, color: Colors.white, size: 16),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13, fontWeight: FontWeight.w500)),
        ),
      ],
    );
  }
}
