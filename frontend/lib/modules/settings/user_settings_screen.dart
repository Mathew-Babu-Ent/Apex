import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/app_config.dart';
import '../../core/config/platform_helper.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/status_badge.dart';
import '../../core/widgets/terms_acceptance_modal.dart';
import 'virtual_hardware_simulator.dart';

/// User Settings Screen organized into dedicated subpages/tabs:
/// 1. User Profile: Edit name, profile photo upload / initials, contact details.
/// 2. Company Settings: Visible strictly to Owner to configure legal details.
/// 3. Invoice Settings: 5 invoice templates, custom text, company logo file upload with bold name fallback, and save folder location.
/// 4. Software Operating Manual: Step-by-step guides with instant search and permission-filtered procedures.
class UserSettingsScreen extends StatefulWidget {
  const UserSettingsScreen({super.key});

  @override
  State<UserSettingsScreen> createState() => _UserSettingsScreenState();
}

class _UserSettingsScreenState extends State<UserSettingsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _hydrated = false;

  bool get isOwner {
    final auth = ApexScope.of(context).authService;
    return auth.roles.contains('Owner') || auth.hasPermission('company.settings');
  }

  bool _hasPerm(String key) => ApexScope.of(context).authService.hasPermission(key);

  // Profile Form Controllers
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _jobTitleCtrl = TextEditingController(text: 'Team Member');
  Color _avatarColor = AppColors.primaryAccent;

  // Profile Photo Upload State
  Uint8List? _avatarBytes;
  String? _avatarFileName;

  // TOTP MFA State
  String? _pendingMfaSecret;
  String? _pendingMfaQr;
  final _mfaCurrentCodeCtrl = TextEditingController();
  final _mfaVerifyCodeCtrl = TextEditingController();

  // Company Settings Form Controllers
  final _compNameCtrl = TextEditingController();
  final _crCtrl = TextEditingController();
  final _vatCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _compPhoneCtrl = TextEditingController();
  final _compEmailCtrl = TextEditingController();
  final _skuPrefixCtrl = TextEditingController(text: 'PR');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hydrated) {
      _hydrated = true;
      final auth = ApexScope.of(context).authService;
      final user = auth.currentUser;
      final company = auth.currentCompany;
      _nameCtrl.text = user?.fullName ?? '';
      _emailCtrl.text = user?.email ?? '';
      _jobTitleCtrl.text = auth.roles.isNotEmpty ? auth.roles.join(', ') : 'Member';
      _compNameCtrl.text = company?.name ?? '';
      _crCtrl.text = company?.crNumber ?? '';
      _vatCtrl.text = company?.vatNumber ?? '';
      _addressCtrl.text = company?.address ?? '';
      _compPhoneCtrl.text = company?.phone ?? '';
      _compEmailCtrl.text = company?.email ?? '';
      _skuPrefixCtrl.text = company?.skuPrefix ?? 'PR';

      final invSettings = company?.invoiceSettings ?? {};
      if (invSettings['template'] is String) {
        _selectedTemplate = invSettings['template'] as String;
      }
      if (invSettings['headerNote'] is String) {
        _invoiceHeaderNoteCtrl.text = invSettings['headerNote'] as String;
      }
      if (invSettings['terms'] is String) {
        _invoiceTermsCtrl.text = invSettings['terms'] as String;
      }
      final bank = invSettings['bankDetails'] is Map ? (invSettings['bankDetails'] as Map) : {};
      if (bank['bankName'] != null && bank['bankName'].toString().isNotEmpty) {
        _bankNameCtrl.text = bank['bankName'].toString();
      }
      if (bank['accountHolder'] != null && bank['accountHolder'].toString().isNotEmpty) {
        _accountHolderCtrl.text = bank['accountHolder'].toString();
      } else if (company != null && company.legalName.isNotEmpty) {
        _accountHolderCtrl.text = company.legalName;
      }
      if (bank['iban'] != null && bank['iban'].toString().isNotEmpty) {
        _ibanCtrl.text = bank['iban'].toString();
      }
      if (bank['accountNumber'] != null && bank['accountNumber'].toString().isNotEmpty) {
        _accountNumberCtrl.text = bank['accountNumber'].toString();
      }
      if (bank['swift'] != null && bank['swift'].toString().isNotEmpty) {
        _swiftCtrl.text = bank['swift'].toString();
      }

      auth.tokenStore.readRegisterPrefix().then((val) {
        if (val != null && val.isNotEmpty && mounted) {
          _registerIdCtrl.text = val;
        }
      });
      auth.tokenStore.readOfflinePin().then((val) {
        if (val != null && val.isNotEmpty && mounted) {
          _offlinePinCtrl.text = val;
        }
      });
      auth.tokenStore.readPrinterType().then((val) {
        if (val != null && val.isNotEmpty && mounted) {
          setState(() => _printerType = val);
        }
      });
      auth.tokenStore.readAutoKickDrawer().then((val) {
        if (mounted) {
          setState(() => _autoKickDrawer = val);
        }
      });
      auth.tokenStore.readSelectedPrinter().then((val) {
        if (mounted && val != null) {
          setState(() => _selectedPrinter = val);
        }
      });
      auth.tokenStore.readAutoPrintOnCheckout().then((val) {
        if (mounted) {
          setState(() => _autoPrintOnCheckout = val);
        }
      });
      _refreshPrinters();
    }
  }

  Future<void> _refreshPrinters() async {
    setState(() => _isLoadingPrinters = true);
    try {
      final hw = ApexScope.of(context).hardwareService;
      final printers = await hw.getAvailablePrinters();
      final selected = await hw.getSelectedPrinter();
      if (mounted) {
        setState(() {
          _detectedPrinters = printers;
          if (selected != null && printers.contains(selected)) {
            _selectedPrinter = selected;
          } else if (printers.isNotEmpty && _selectedPrinter == null) {
            _selectedPrinter = printers.first;
          }
          _isLoadingPrinters = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingPrinters = false);
    }
  }

  // Terminal & Hardware Settings State
  final _registerIdCtrl = TextEditingController(text: 'R1');
  final _offlinePinCtrl = TextEditingController(text: '1234');
  String _printerType = 'ESC_POS_80';
  bool _autoKickDrawer = true;
  String? _selectedPrinter;
  bool _autoPrintOnCheckout = true;
  List<String> _detectedPrinters = [];
  bool _isLoadingPrinters = false;

  // Invoice Settings State
  String _selectedTemplate = 'Standard Minimalist';
  bool _hasLogo = false;
  String? _uploadedLogoName;
  int _activeTabIndex = 0;
  bool _useCustomFolder = false;
  final _customFolderCtrl = TextEditingController();
  final _invoiceHeaderNoteCtrl = TextEditingController(text: 'Thank you for your business with Apex Commercial Trading.');
  final _invoiceTermsCtrl = TextEditingController(text: 'Payment due upon receipt unless on an approved Customer Tab.');
  final _bankNameCtrl = TextEditingController(text: 'Apex Commercial Bank');
  final _accountHolderCtrl = TextEditingController(text: 'Apex Commercial Enterprise W.L.L.');
  final _ibanCtrl = TextEditingController(text: 'BH00APEX00001234567890');
  final _accountNumberCtrl = TextEditingController(text: '1234567890');
  final _swiftCtrl = TextEditingController(text: 'APEXBHBM');

  // POS & Print Customization State
  final _receiptTaglineCtrl = TextEditingController(text: 'High Performance Systems & Warranty Center');
  final _receiptPhoneCtrl = TextEditingController(text: '+973 17 000 000');
  final _receiptSocialCtrl = TextEditingController(text: 'www.apexerp.bh • @apex.bh');
  final _receiptReturnPolicyCtrl = TextEditingController(text: 'Goods returnable within 3 days with original invoice & tags.');
  final _receiptFooterNoteCtrl = TextEditingController(text: 'Thank you for choosing Apex! Visit us again.');
  bool _showCrOnReceipt = true;
  bool _showVatOnReceipt = true;
  bool _showBarcodeOnReceipt = true;
  bool _showCashierOnReceipt = true;
  String _receiptPaperWidth = '80mm';

  // Manual Search Query
  String _manualSearchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index != _activeTabIndex && mounted) {
        setState(() => _activeTabIndex = _tabController.index);
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _pickAvatarPhoto() async {
    try {
      final picked = await PlatformHelper.pickAttachmentFile();
      if (picked == null || !mounted) return;
      final lowerName = picked.fileName.toLowerCase();
      if (!lowerName.endsWith('.png') &&
          !lowerName.endsWith('.jpg') &&
          !lowerName.endsWith('.jpeg') &&
          !lowerName.endsWith('.webp')) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select an image file (PNG, JPG, or WebP).'),
            backgroundColor: AppColors.warning,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      final rawBase64 = picked.dataUri.contains(',')
          ? picked.dataUri.split(',').last
          : picked.dataUri;
      final bytes = base64Decode(rawBase64);
      setState(() {
        _avatarBytes = bytes;
        _avatarFileName = picked.fileName;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Profile photo "${picked.fileName}" uploaded!'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not load profile photo: $e'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _removeAvatarPhoto() {
    setState(() {
      _avatarBytes = null;
      _avatarFileName = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Profile photo removed. Initial avatar active.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _pickLogoFile() async {
    try {
      final picked = await PlatformHelper.pickAttachmentFile();
      if (picked == null || !mounted) return;
      setState(() {
        _hasLogo = true;
        _uploadedLogoName = picked.fileName;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Logo file "${picked.fileName}" selected.'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on UnsupportedError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Logo picker available in desktop app.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load logo file: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  void _removeLogo() {
    setState(() {
      _hasLogo = false;
      _uploadedLogoName = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Logo removed. Company name will render in bold on invoices.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ApexScope.of(context).authService;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('User Settings & Software Hub', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Manage your personal profile, company details, MFA security, backups, and operating manual.', style: AppTypography.bodySecondary),
                ],
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.primaryAccent.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.verified, size: 14, color: AppColors.primaryAccent),
                        const SizedBox(width: 6),
                        Text(
                          'v${AppConfig.appVersion} • Bahrain Enterprise Edition',
                          style: AppTypography.metadata.copyWith(
                            color: AppColors.primaryAccent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.verified_user_outlined, size: 16, color: AppColors.primaryAccent),
                        const SizedBox(width: 8),
                        Text(
                          'Roles: ${auth.roles.isEmpty ? 'Member' : auth.roles.join(', ')}',
                          style: AppTypography.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Subpage Navigation Bar
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: AppColors.primaryAccent,
              unselectedLabelColor: AppColors.secondaryText,
              indicatorColor: AppColors.primaryAccent,
              indicatorWeight: 3,
              labelStyle: AppTypography.buttonText.copyWith(fontWeight: FontWeight.w600),
              tabs: [
                const Tab(icon: Icon(Icons.person_outline, size: 18), text: 'User Profile'),
                Tab(
                  icon: Icon(Icons.business_outlined, size: 18, color: isOwner ? null : AppColors.mutedText),
                  text: isOwner ? 'Company Settings' : 'Company (Owner Only)',
                ),
                const Tab(icon: Icon(Icons.receipt_long_outlined, size: 18), text: 'Invoice Settings'),
                const Tab(icon: Icon(Icons.point_of_sale_outlined, size: 18), text: 'Terminal & Hardware'),
                const Tab(icon: Icon(Icons.menu_book_outlined, size: 18), text: 'Operating Manual'),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Subpages Viewport
          if (_activeTabIndex == 0)
            _buildUserProfilePage()
          else if (_activeTabIndex == 1)
            _buildCompanySettingsPage()
          else if (_activeTabIndex == 2)
            _buildInvoiceSettingsPage()
          else if (_activeTabIndex == 3)
            _buildTerminalHardwarePage()
          else
            _buildSoftwareManualPage(),

          const SizedBox(height: 32),
          Center(
            child: Text(
              'Apex Financial OS & POS • Version ${AppConfig.appVersion} • Bahrain Enterprise Edition • Lakebase Ledger Engine',
              style: AppTypography.metadata.copyWith(color: AppColors.mutedText),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  // 1. User Profile Subpage
  Widget _buildUserProfilePage() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppCard(
            title: 'Personal Profile & Avatar',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Stack(
                      children: [
                        CircleAvatar(
                          radius: 38,
                          backgroundColor: _avatarColor,
                          backgroundImage: _avatarBytes != null ? MemoryImage(_avatarBytes!) : null,
                          child: _avatarBytes == null
                              ? Text(
                                  _nameCtrl.text.trim().isNotEmpty
                                      ? _nameCtrl.text.trim().split(' ').map((n) => n[0]).take(2).join()
                                      : 'AD',
                                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                                )
                              : null,
                        ),
                        if (_avatarBytes == null)
                          Positioned(
                            bottom: 0,
                            right: 0,
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _avatarColor = _avatarColor == AppColors.primaryAccent
                                      ? Colors.teal
                                      : (_avatarColor == Colors.teal ? Colors.deepPurple : AppColors.primaryAccent);
                                });
                              },
                              child: CircleAvatar(
                                radius: 12,
                                backgroundColor: AppColors.surface,
                                child: const Icon(Icons.palette, size: 14, color: AppColors.primaryAccent),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(_nameCtrl.text.isEmpty ? 'Apex User' : _nameCtrl.text, style: AppTypography.sectionHeading.copyWith(fontSize: 18)),
                              const SizedBox(width: 10),
                              StatusBadge(
                                label: ApexScope.of(context).authService.roles.isNotEmpty
                                    ? ApexScope.of(context).authService.roles.first
                                    : 'Member',
                                variant: BadgeVariant.information,
                              ),
                              const SizedBox(width: 8),
                              StatusBadge(
                                label: ApexScope.of(context).authService.currentUser?.isMfaEnabled == true
                                    ? '2FA Enabled'
                                    : '2FA Optional',
                                variant: ApexScope.of(context).authService.currentUser?.isMfaEnabled == true
                                    ? BadgeVariant.success
                                    : BadgeVariant.warning,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(_jobTitleCtrl.text, style: AppTypography.bodySecondary),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              ElevatedButton.icon(
                                onPressed: _pickAvatarPhoto,
                                icon: const Icon(Icons.photo_camera_outlined, size: 15),
                                label: Text(_avatarBytes != null ? 'Change Photo' : 'Upload Profile Photo'),
                                style: ElevatedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                ),
                              ),
                              if (_avatarBytes != null)
                                OutlinedButton.icon(
                                  onPressed: _removeAvatarPhoto,
                                  icon: const Icon(Icons.delete_outline, size: 15, color: AppColors.danger),
                                  label: const Text('Remove Photo', style: TextStyle(color: AppColors.danger)),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  ),
                                ),
                              if (_avatarBytes != null && _avatarFileName != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(_avatarFileName!, style: AppTypography.metadata),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                const Divider(height: 1, color: AppColors.borderSubtle),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(labelText: 'Full Display Name *'),
                        onChanged: (val) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _jobTitleCtrl,
                        decoration: const InputDecoration(labelText: 'Job Title / Organization Role *'),
                        onChanged: (val) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _emailCtrl,
                        decoration: const InputDecoration(labelText: 'Account Login Email *'),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _phoneCtrl,
                        decoration: const InputDecoration(labelText: 'Mobile Phone Number *'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () async {
                      final auth = ApexScope.of(context).authService;
                      final res = await auth.updateProfile(
                        fullName: _nameCtrl.text.trim(),
                        phone: _phoneCtrl.text.trim(),
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.success ? 'Profile updated on server!' : (res.error ?? 'Update failed')),
                          backgroundColor: res.success ? AppColors.success : AppColors.danger,
                        ),
                      );
                    },
                    child: const Text('Save Profile Details'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AppCard(
            title: 'Two-Factor Authentication (TOTP MFA) & Offline Backup',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ApexScope.of(context).authService.currentUser?.isMfaEnabled == true)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: _mfaCurrentCodeCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        counterText: '',
                        labelText: 'Current 6-digit TOTP Code (required to rotate MFA secret)',
                      ),
                    ),
                  ),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () async {
                        final auth = ApexScope.of(context).authService;
                        final res = await auth.setupMfa(
                          currentTotpCode: _mfaCurrentCodeCtrl.text.trim().isEmpty
                              ? null
                              : _mfaCurrentCodeCtrl.text.trim(),
                        );
                        if (!mounted) return;
                        if (!res.success) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(res.error ?? 'MFA setup failed'), backgroundColor: AppColors.danger),
                          );
                          return;
                        }
                        setState(() {
                          _pendingMfaSecret = res.secret;
                          _pendingMfaQr = res.qrCodeUrl;
                        });
                      },
                      icon: const Icon(Icons.security, size: 16),
                      label: Text(
                        ApexScope.of(context).authService.currentUser?.isMfaEnabled == true
                            ? 'Rotate Authenticator Key'
                            : 'Setup TOTP Authenticator',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final store = ApexScope.of(context).apexStore;
                        final path = await store.exportOfflineBackupFile();
                        await Clipboard.setData(ClipboardData(text: store.buildOfflineBackupJson()));
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Ledger JSON backup copied & saved to $path')),
                        );
                      },
                      icon: const Icon(Icons.download_for_offline_outlined, size: 16),
                      label: const Text('Export Offline JSON Ledger Backup'),
                    ),
                  ],
                ),
                if (_pendingMfaSecret != null) ...[
                  const SizedBox(height: 14),
                  SelectableText(
                    'Authenticator Secret: $_pendingMfaSecret',
                    style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace'),
                  ),
                  if (_pendingMfaQr != null)
                    Text('URI / QR Ready (${_pendingMfaQr!.length} chars)', style: AppTypography.metadata),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      SizedBox(
                        width: 180,
                        child: TextField(
                          controller: _mfaVerifyCodeCtrl,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          decoration: const InputDecoration(counterText: '', labelText: '6-Digit Verify Code'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        onPressed: () async {
                          final auth = ApexScope.of(context).authService;
                          final res = await auth.verifyMfa(_mfaVerifyCodeCtrl.text.trim());
                          if (!mounted) return;
                          if (res.success) {
                            setState(() {
                              _pendingMfaSecret = null;
                              _pendingMfaQr = null;
                              _mfaVerifyCodeCtrl.clear();
                              _mfaCurrentCodeCtrl.clear();
                            });
                          }
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(res.success ? 'Two-Factor Authentication Activated!' : (res.error ?? 'Failed')),
                              backgroundColor: res.success ? AppColors.success : AppColors.danger,
                            ),
                          );
                        },
                        child: const Text('Activate MFA'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 2. Company Settings Subpage
  Widget _buildCompanySettingsPage() {
    if (!isOwner) {
      return Center(
        child: Container(
          width: 440,
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.admin_panel_settings_outlined, size: 48, color: AppColors.warning),
              const SizedBox(height: 14),
              Text('Owner Access Required', style: AppTypography.sectionHeading),
              const SizedBox(height: 8),
              Text(
                'Company settings and legal enterprise details are restricted to Company Owners. Switch the active role view to "Owner" in the top right to preview.',
                textAlign: TextAlign.center,
                style: AppTypography.bodySecondary,
              ),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppCard(
            title: 'Company Legal & Tax Profile',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _compNameCtrl,
                        decoration: const InputDecoration(labelText: 'Company Legal Name *', hintText: 'Apex Artisan Roastery W.L.L.'),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _crCtrl,
                        decoration: const InputDecoration(labelText: 'Commercial Registration (CR) Number *', hintText: '104820-1'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _vatCtrl,
                        decoration: const InputDecoration(labelText: 'Tax Identification Number (TRN) *', hintText: '200019283700002'),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _addressCtrl,
                        decoration: const InputDecoration(labelText: 'Official Registered Address *', hintText: 'Apex Headquarters, Financial District'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _compPhoneCtrl,
                        decoration: const InputDecoration(labelText: 'Company Phone *', hintText: '+973 17 000 000'),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _compEmailCtrl,
                        decoration: const InputDecoration(labelText: 'Company General Email *', hintText: 'contact@apexerp.bh'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _skuPrefixCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Inventory SKU Prefix Format',
                    hintText: 'PR (enforces PR-XXX, e.g. PR-001)',
                    helperText: '2-6 uppercase letters. Products created will require PREFIX-XXX (e.g. PR-001).',
                  ),
                ),
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () async {
                      final auth = ApexScope.of(context).authService;
                      final res = await auth.updateCompanySettings(
                        name: _compNameCtrl.text.trim(),
                        crNumber: _crCtrl.text.trim(),
                        vatNumber: _vatCtrl.text.trim(),
                        address: _addressCtrl.text.trim(),
                        skuPrefix: _skuPrefixCtrl.text.trim(),
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.success ? 'Company settings saved on server!' : (res.error ?? 'Failed to save')),
                          backgroundColor: res.success ? AppColors.success : AppColors.danger,
                        ),
                      );
                    },
                    child: const Text('Save Company Settings'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 3. Invoice Settings Subpage (5 Templates + Logo Upload / Bold Fallback)
  Widget _buildInvoiceSettingsPage() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left: Configuration Controls
              Expanded(
                flex: 3,
                child: Column(
                  children: [
                    // Invoice Save Folder Location Setting
                    AppCard(
                      title: 'Invoice Storage & Save Destination',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Select where invoices and receipts are automatically archived on your computer.', style: AppTypography.metadata),
                          const SizedBox(height: 12),
                          Column(
                            children: [
                              RadioListTile<bool>(
                                value: false,
                                groupValue: _useCustomFolder,
                                onChanged: (val) async {
                                  final store = ApexScope.of(context).apexStore;
                                  final defFolder = await PlatformHelper.getDefaultReceiptsFolder();
                                  await store.setPosReceiptsFolder(defFolder);
                                  if (mounted) setState(() => _useCustomFolder = val ?? false);
                                },
                                title: const Text('Default Storage Folder (Documents\\Apex\\Receipts\\)'),
                                subtitle: const Text('Automatically created writable folder for receipts and tax invoices'),
                              ),
                              RadioListTile<bool>(
                                value: true,
                                groupValue: _useCustomFolder,
                                onChanged: (val) => setState(() => _useCustomFolder = val ?? true),
                                title: const Text('Custom Local Folder'),
                                subtitle: const Text('Browse via File Explorer or type a folder path'),
                              ),
                            ],
                          ),
                          if (_useCustomFolder) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _customFolderCtrl,
                                    onChanged: (v) =>
                                        ApexScope.of(context).apexStore.setPosReceiptsFolder(v),
                                    decoration: const InputDecoration(
                                      labelText: 'Custom Folder Path',
                                      hintText: 'e.g. D:\\MyInvoices\\',
                                      prefixIcon: Icon(Icons.folder_open, size: 18),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final store = ApexScope.of(context).apexStore;
                                    final picked = await PlatformHelper.pickDirectory(
                                      initialDirectory: _customFolderCtrl.text.trim(),
                                    );
                                    if (picked != null && mounted) {
                                      setState(() => _customFolderCtrl.text = picked);
                                      await store.setPosReceiptsFolder(picked);
                                    }
                                  },
                                  icon: const Icon(Icons.folder_outlined, size: 18),
                                  label: const Text('Browse'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // 5 Invoice Templates & Logo Upload
                    AppCard(
                      title: 'Invoice Template & Logo Customization',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 5 Templates Selection
                          DropdownButtonFormField<String>(
                            value: _selectedTemplate,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Select Invoice Template (5 Available) *'),
                            items: const [
                              DropdownMenuItem(value: 'Standard Minimalist', child: Text('1. Standard Minimalist (Clean Accent)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem(value: 'Modern Corporate', child: Text('2. Modern Corporate (Dark Banner)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem(value: 'Classic Professional', child: Text('3. Classic Professional (Formal Grid)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem(value: 'Compact Thermal', child: Text('4. Compact Thermal (Dense Layout)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem(value: 'Clean Studio', child: Text('5. Clean Studio (Refined Minimal)', overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: (val) {
                              if (val != null) setState(() => _selectedTemplate = val);
                            },
                          ),
                          const SizedBox(height: 18),

                          // Logo Upload Option
                          Text('Company Brand Logo', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                          const SizedBox(height: 6),
                          Text(
                            'Upload a brand logo file for invoices. If omitted, your company name will be rendered automatically in bold.',
                            style: AppTypography.metadata,
                          ),
                          const SizedBox(height: 10),

                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: _hasLogo ? AppColors.primaryAccent : AppColors.surface,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Center(
                                    child: _hasLogo
                                        ? const Text('LOGO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))
                                        : const Icon(Icons.image_outlined, color: AppColors.secondaryText),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _hasLogo ? (_uploadedLogoName ?? 'Company Logo File') : 'No Logo Uploaded',
                                        style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                      ),
                                      Text(
                                        _hasLogo
                                            ? 'Graphic mark active on all generated invoices'
                                            : 'Company name renders in BOLD by default',
                                        style: AppTypography.metadata,
                                      ),
                                    ],
                                  ),
                                ),
                                if (_hasLogo) ...[
                                  OutlinedButton.icon(
                                    onPressed: _removeLogo,
                                    icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                                    label: const Text('Remove', style: TextStyle(color: AppColors.danger)),
                                  ),
                                ] else ...[
                                  ElevatedButton.icon(
                                    onPressed: _pickLogoFile,
                                    icon: const Icon(Icons.upload_file, size: 16),
                                    label: const Text('Upload Logo File'),
                                  ),
                                ],
                              ],
                            ),
                          ),

                          const SizedBox(height: 16),

                          TextField(
                            controller: _invoiceHeaderNoteCtrl,
                            decoration: const InputDecoration(labelText: 'Invoice Header Greeting / Note'),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _invoiceTermsCtrl,
                            maxLines: 2,
                            decoration: const InputDecoration(labelText: 'Default Payment Terms & Notes'),
                            onChanged: (_) => setState(() {}),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Default Bank Wire Details Card
                    AppCard(
                      title: 'Default Bank Wire Payment Details',
                      subtitle: 'These details appear on new invoices and can be edited per-invoice.',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: _bankNameCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Bank Name *',
                                    hintText: 'e.g. National Bank of Bahrain (NBB)',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: _accountHolderCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Beneficiary / Account Holder *',
                                    hintText: 'e.g. Apex Commercial Trading W.L.L.',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: _ibanCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'IBAN Number *',
                                    hintText: 'e.g. BH67NBOB00000012345678',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _accountNumberCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Account Number',
                                    hintText: 'e.g. 0012345678',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _swiftCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'SWIFT / BIC',
                                    hintText: 'e.g. NBOBBHBM',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Align(
                            alignment: Alignment.centerRight,
                            child: ElevatedButton.icon(
                              icon: const Icon(Icons.save_outlined, size: 16),
                              label: const Text('Save Invoice & Bank Settings'),
                              onPressed: () async {
                                final auth = ApexScope.of(context).authService;
                                final res = await auth.updateCompanySettings(
                                  invoiceSettings: {
                                    'template': _selectedTemplate,
                                    'headerNote': _invoiceHeaderNoteCtrl.text.trim(),
                                    'terms': _invoiceTermsCtrl.text.trim(),
                                    'bankDetails': {
                                      'bankName': _bankNameCtrl.text.trim(),
                                      'accountHolder': _accountHolderCtrl.text.trim(),
                                      'iban': _ibanCtrl.text.trim(),
                                      'accountNumber': _accountNumberCtrl.text.trim(),
                                      'swift': _swiftCtrl.text.trim(),
                                    },
                                  },
                                );
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(res.success
                                        ? 'Invoice & bank wire settings saved on server!'
                                        : (res.error ?? 'Failed to save')),
                                    backgroundColor: res.success ? AppColors.success : AppColors.danger,
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // POS Receipt & Document Print Customization Card
                    AppCard(
                      title: 'POS Thermal Receipt & Print Customization',
                      subtitle: 'Customize branding, policy text, and tax disclosures on thermal receipts and printouts.',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _receiptTaglineCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Header Tagline / Subtitle',
                                    hintText: 'e.g. High Performance Systems & Warranty Center',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _receiptPhoneCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Receipt Contact Phone',
                                    hintText: '+973 17 000 000',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _receiptSocialCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Website / Instagram Handle',
                                    hintText: 'www.apexerp.bh • @apex.bh',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: _receiptPaperWidth,
                                  isExpanded: true,
                                  decoration: const InputDecoration(labelText: 'Thermal Paper Width *'),
                                  items: const [
                                    DropdownMenuItem(
                                      value: '80mm',
                                      child: Text('80mm Standard (Desktop Thermal)', overflow: TextOverflow.ellipsis),
                                    ),
                                    DropdownMenuItem(
                                      value: '58mm',
                                      child: Text('58mm Condensed (Portable Mini)', overflow: TextOverflow.ellipsis),
                                    ),
                                  ],
                                  onChanged: (val) {
                                    if (val != null) setState(() => _receiptPaperWidth = val);
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 16,
                            runSpacing: 8,
                            children: [
                              FilterChip(
                                label: const Text('Show CR Number'),
                                selected: _showCrOnReceipt,
                                onSelected: (v) => setState(() => _showCrOnReceipt = v),
                              ),
                              FilterChip(
                                label: const Text('Show TRN / VAT Number'),
                                selected: _showVatOnReceipt,
                                onSelected: (v) => setState(() => _showVatOnReceipt = v),
                              ),
                              FilterChip(
                                label: const Text('Print Receipt Barcode'),
                                selected: _showBarcodeOnReceipt,
                                onSelected: (v) => setState(() => _showBarcodeOnReceipt = v),
                              ),
                              FilterChip(
                                label: const Text('Show Cashier Name'),
                                selected: _showCashierOnReceipt,
                                onSelected: (v) => setState(() => _showCashierOnReceipt = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _receiptReturnPolicyCtrl,
                            maxLines: 2,
                            decoration: const InputDecoration(
                              labelText: 'Return & Exchange Policy Notice',
                              hintText: 'e.g. Goods returnable within 3 days with original invoice and tags.',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _receiptFooterNoteCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Receipt Footer Thank You Message',
                              hintText: 'e.g. Thank you for choosing Apex! Visit us again.',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 20),

              // Right: Live Invoice Preview (Reflects chosen template & logo)
              Expanded(
                flex: 2,
                child: AppCard(
                  title: 'Live Tax Invoice Preview (A4)',
                  subtitle: 'Template: $_selectedTemplate',
                  child: _buildTemplatePreview(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTemplatePreview() {
    final isDarkBanner = _selectedTemplate == 'Modern Corporate';
    final isClassic = _selectedTemplate == 'Classic Professional';
    final isCompact = _selectedTemplate == 'Compact Thermal';

    final compName = _compNameCtrl.text.trim().isNotEmpty ? _compNameCtrl.text.trim() : 'APEX COMMERCIAL ENTERPRISE W.L.L.';
    final crNumber = _crCtrl.text.trim().isNotEmpty ? _crCtrl.text.trim() : '104820-1';
    final trnNumber = _vatCtrl.text.trim().isNotEmpty ? _vatCtrl.text.trim() : '200019283700002';
    final address = _addressCtrl.text.trim().isNotEmpty ? _addressCtrl.text.trim() : 'Building 142, Road 2408, Block 324, Manama, Bahrain';

    return Container(
      padding: EdgeInsets.all(isCompact ? 14 : 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isClassic ? const Color(0xFF0F172A) : const Color(0xFFCBD5E1),
          width: isClassic ? 1.5 : 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Banner / Header based on Template
          if (isDarkBanner) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (_hasLogo)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                      child: const Text('LOGO', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Color(0xFF0F172A))),
                    )
                  else
                    Expanded(
                      child: Text(
                        compName.toUpperCase(),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 0.6),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('TAX INVOICE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                      Text('فاتورة ضريبية', style: TextStyle(color: Colors.white70, fontSize: 9)),
                    ],
                  ),
                ],
              ),
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_hasLogo) ...[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Center(
                      child: Text('LOGO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                  ),
                ] else ...[
                  Expanded(
                    child: Text(
                      compName.toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFF0F172A),
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'TAX INVOICE',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: isClassic ? const Color(0xFF0F172A) : AppColors.primaryAccent,
                      ),
                    ),
                    const Text('فاتورة ضريبية', style: TextStyle(fontSize: 9, color: Color(0xFF64748B))),
                  ],
                ),
              ],
            ),
          ],

          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 8),

          // Company details & Invoice meta
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('CR No: $crNumber • VAT TRN: $trnNumber', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                    const SizedBox(height: 2),
                    Text(address, style: const TextStyle(fontSize: 8.5, color: Color(0xFF64748B))),
                    if (_compPhoneCtrl.text.isNotEmpty || _compEmailCtrl.text.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'Tel: ${_compPhoneCtrl.text.isEmpty ? "+973 17 000 000" : _compPhoneCtrl.text} | ${_compEmailCtrl.text}',
                          style: const TextStyle(fontSize: 8.5, color: Color(0xFF64748B)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Text('Invoice: INV-2026-0042', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                      Text('Date: 15 Nov 2026', style: TextStyle(fontSize: 8, color: Color(0xFF64748B))),
                      Text('Status: PAID (مسددة)', style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF16A34A))),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          // Customer Box
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: const [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('BILLED TO / فاتورة إلى:', style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                    SizedBox(height: 2),
                    Text('Al-Manama Trading Co. W.L.L.', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                    Text('CR: 87421-2 • TRN: 200084729100002', style: TextStyle(fontSize: 8, color: Color(0xFF64748B))),
                  ],
                ),
                Text('Standard 10% VAT', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w600, color: Color(0xFF0284C7))),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Itemized Table
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFE2E8F0)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  color: const Color(0xFFF8FAFC),
                  child: const Row(
                    children: [
                      Expanded(flex: 4, child: Text('Description / البيان', style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      Expanded(flex: 1, child: Text('Qty', textAlign: TextAlign.center, style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      Expanded(flex: 2, child: Text('Unit (BHD)', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      Expanded(flex: 1, child: Text('VAT', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                      Expanded(flex: 2, child: Text('Total', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: const Row(
                    children: [
                      Expanded(flex: 4, child: Text('Specialty Roasting Blend', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))),
                      Expanded(flex: 1, child: Text('3 pcs', textAlign: TextAlign.center, style: TextStyle(fontSize: 8, color: Color(0xFF475569)))),
                      Expanded(flex: 2, child: Text('5.000', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, color: Color(0xFF475569)))),
                      Expanded(flex: 1, child: Text('10%', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, color: Color(0xFF0284C7)))),
                      Expanded(flex: 2, child: Text('15.000', textAlign: TextAlign.right, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)))),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: const Row(
                    children: [
                      Expanded(flex: 4, child: Text('Single Origin Filter Pack (250g)', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))),
                      Expanded(flex: 1, child: Text('2 pcs', textAlign: TextAlign.center, style: TextStyle(fontSize: 8, color: Color(0xFF475569)))),
                      Expanded(flex: 2, child: Text('4.000', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, color: Color(0xFF475569)))),
                      Expanded(flex: 1, child: Text('10%', textAlign: TextAlign.right, style: TextStyle(fontSize: 8, color: Color(0xFF0284C7)))),
                      Expanded(flex: 2, child: Text('8.000', textAlign: TextAlign.right, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)))),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Financial Summary
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Subtotal (Excl. VAT):', style: TextStyle(fontSize: 8.5, color: Color(0xFF64748B))),
                    Text('23.000 BHD', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
                  ],
                ),
                const SizedBox(height: 3),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Standard VAT (10% NBR):', style: TextStyle(fontSize: 8.5, color: Color(0xFF64748B))),
                    Text('2.300 BHD', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: Color(0xFF0284C7))),
                  ],
                ),
                const SizedBox(height: 4),
                const Divider(height: 1, color: Color(0xFFCBD5E1)),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const [
                    Text('Total Payable (شامل الضريبة):', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                    Text('25.300 BHD', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: AppColors.primaryAccent)),
                  ],
                ),
                const SizedBox(height: 3),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Payment Tender:', style: TextStyle(fontSize: 7.5, color: Color(0xFF64748B))),
                    Text('Split Tender (Cash: 15.000 • Bank: 10.300 BHD)', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w600, color: Color(0xFF16A34A))),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Compliance & QR Footer
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.qr_code_2, size: 28, color: Color(0xFF0F172A)),
                    Text('NBR QR', style: TextStyle(fontSize: 6, fontWeight: FontWeight.bold, color: Color(0xFF64748B))),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Notes: ${_invoiceHeaderNoteCtrl.text}', style: const TextStyle(fontSize: 7.5, color: Color(0xFF64748B)), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text('Terms: ${_invoiceTermsCtrl.text}', style: const TextStyle(fontSize: 7.5, color: Color(0xFF64748B)), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text('Bank: ${_bankNameCtrl.text} • IBAN: ${_ibanCtrl.text}', style: const TextStyle(fontSize: 7.5, color: Color(0xFF64748B)), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Builder(builder: (ctx) {
                      final storeFolder = ApexScope.of(ctx).apexStore.posReceiptsFolder;
                      final displayFolder = _useCustomFolder && _customFolderCtrl.text.trim().isNotEmpty
                          ? _customFolderCtrl.text.trim()
                          : (storeFolder.isNotEmpty ? storeFolder : 'Documents\\Apex\\Receipts\\');
                      return Text('Archive: $displayFolder', style: const TextStyle(fontSize: 7, color: Color(0xFF94A3B8)), maxLines: 1, overflow: TextOverflow.ellipsis);
                    }),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // 4. Terminal & Hardware Subpage
  Widget _buildTerminalHardwarePage() {
    final scope = ApexScope.of(context);
    final auth = scope.authService;
    final store = scope.apexStore;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Register Terminal Identification
          AppCard(
            title: 'POS Register Terminal Identification',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Configure the unique identifier for this checkout workstation. The Register ID prefixes offline sales receipts (e.g. REC-R1-0001) preventing sequence number collisions when multiple laptops operate offline simultaneously.',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    SizedBox(
                      width: 220,
                      child: TextField(
                        controller: _registerIdCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Register ID Prefix',
                          hintText: 'e.g. R1, R2, POS-1',
                          prefixIcon: Icon(Icons.badge_outlined, size: 18),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final prefix = _registerIdCtrl.text.trim().toUpperCase();
                        if (prefix.isEmpty) return;
                        await auth.tokenStore.saveRegisterPrefix(prefix);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Register ID set to "$prefix". Future receipts will use prefix "REC-$prefix-".'),
                            backgroundColor: AppColors.success,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.save, size: 16),
                      label: const Text('Save Register ID'),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 2. Offline Cashier PIN Security
          AppCard(
            title: 'Offline Cashier PIN Security',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Set the 4-digit emergency PIN used to unlock the POS cash register in under 1 second when the computer is offline without internet access or during quick staff handovers.',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    SizedBox(
                      width: 180,
                      child: TextField(
                        controller: _offlinePinCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '4-Digit PIN',
                          hintText: '••••',
                          prefixIcon: Icon(Icons.pin_outlined, size: 18),
                          counterText: '',
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final pin = _offlinePinCtrl.text.trim();
                        if (pin.length != 4 || int.tryParse(pin) == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('PIN must be exactly 4 numeric digits.'),
                              backgroundColor: AppColors.danger,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                          return;
                        }
                        await auth.tokenStore.saveOfflinePin(pin);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Offline Cashier PIN updated successfully.'),
                            backgroundColor: AppColors.success,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.lock_reset, size: 16),
                      label: const Text('Update PIN'),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 3. Thermal Receipt Printing & Cash Drawer Hardware
          AppCard(
            title: 'Receipt Printer & Cash Drawer Hardware',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Select your physical receipt printer (e.g. Epson TM-T20), configure automated printing, and test hardware pulses.',
                  style: AppTypography.bodySecondary,
                ),
                const SizedBox(height: 16),

                // Windows Printer Selection
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _detectedPrinters.contains(_selectedPrinter) ? _selectedPrinter : null,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: 'Windows Printer Queue',
                          hintText: _isLoadingPrinters
                              ? 'Scanning Windows printers...'
                              : (_detectedPrinters.isEmpty ? 'No printers detected' : 'Select target printer'),
                          prefixIcon: const Icon(Icons.print, size: 18),
                        ),
                        items: _detectedPrinters.map((p) {
                          final isEpson = p.toLowerCase().contains('epson') || p.toLowerCase().contains('tm-t20');
                          return DropdownMenuItem<String>(
                            value: p,
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    p,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: isEpson ? FontWeight.bold : FontWeight.normal),
                                  ),
                                ),
                                if (isEpson) ...[
                                  const SizedBox(width: 8),
                                  const StatusBadge(label: 'Epson POS', variant: BadgeVariant.success),
                                ],
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() => _selectedPrinter = val);
                          auth.tokenStore.saveSelectedPrinter(val);
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    IconButton.filledTonal(
                      onPressed: _isLoadingPrinters ? null : _refreshPrinters,
                      icon: _isLoadingPrinters
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.refresh, size: 18),
                      tooltip: 'Refresh Windows Printers',
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                RadioListTile<String>(
                  value: 'ESC_POS_80',
                  groupValue: _printerType,
                  title: const Text('80mm Standard Thermal Receipt (ESC/POS)', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Direct thermal printer byte sequence with 10% VAT table and paper cut (Epson TM-T20).'),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() => _printerType = val);
                    auth.tokenStore.savePrinterType(val);
                  },
                ),
                RadioListTile<String>(
                  value: 'ESC_POS_58',
                  groupValue: _printerType,
                  title: const Text('58mm Compact Thermal Receipt (ESC/POS)', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Condensed 32-character line format for mini desktop thermal receipt printers.'),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() => _printerType = val);
                    auth.tokenStore.savePrinterType(val);
                  },
                ),
                RadioListTile<String>(
                  value: 'PDF',
                  groupValue: _printerType,
                  title: const Text('Standard PDF Document Archive', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Saves PDF receipt file to your local Documents folder with print dialog.'),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() => _printerType = val);
                    auth.tokenStore.savePrinterType(val);
                  },
                ),

                const SizedBox(height: 12),
                const Divider(height: 1, color: AppColors.border),
                const SizedBox(height: 12),

                SwitchListTile(
                  value: _autoPrintOnCheckout,
                  title: const Text('Auto-Print Receipt on Checkout Completion', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Directly spools the simplified tax invoice to the printer immediately upon confirming a sale.'),
                  onChanged: (val) {
                    setState(() => _autoPrintOnCheckout = val);
                    auth.tokenStore.saveAutoPrintOnCheckout(val);
                  },
                ),

                SwitchListTile(
                  value: _autoKickDrawer,
                  title: const Text('Auto-Pulse Cash Drawer on Cash Sale', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Sends electrical kick pulse [0x1B, 0x70, 0x00, 0x19, 0xFA] to pop open the drawer automatically on cash checkout.'),
                  onChanged: (val) {
                    setState(() => _autoKickDrawer = val);
                    auth.tokenStore.saveAutoKickDrawer(val);
                  },
                ),

                const SizedBox(height: 16),
                const Text('Hardware Actions & Diagnostics', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 10),

                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () async {
                        final hw = scope.hardwareService;
                        final company = scope.authService.currentCompany;
                        final success = await hw.printTestReceipt(
                          printerName: _selectedPrinter,
                          companyName: company?.name ?? 'Zygard Inc.',
                          crNumber: company?.crNumber ?? '121212',
                          vatNumber: company?.vatNumber ?? '123123123',
                        );
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(success
                                ? 'Test receipt sent to "${_selectedPrinter ?? 'Default'}" successfully.'
                                : 'Failed to print. Ensure printer is connected and selected in dropdown.'),
                            backgroundColor: success ? AppColors.success : AppColors.danger,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.print, size: 16),
                      label: const Text('Test Print (Epson TM-T20)'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final hw = scope.hardwareService;
                        await hw.kickCashDrawer(printerName: _selectedPrinter);
                        SystemSound.play(SystemSoundType.click);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Cash drawer kick pulse sent to DK port.'),
                            backgroundColor: AppColors.primaryAccent,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.point_of_sale, size: 16),
                      label: const Text('Test Cash Drawer Kick'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => VirtualHardwareSimulator.show(context),
                      icon: const Icon(Icons.devices, size: 16),
                      label: const Text('Open Virtual Simulator'),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 4. Local SQLite Database & Sync Engine Status
          AppCard(
            title: 'Local Storage Engine & Cloud Sync Hub',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.successLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(Icons.cloud_sync, color: AppColors.success, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Offline-First Background Batch Sync', style: AppTypography.cardHeading),
                          Text(
                            store.syncEngine.syncIntervalMinutes == 0
                                ? 'All operations write to local SQLite in <2ms. Cloud sync runs manually only • Pending queue: ${store.syncEngine.pendingCount}.'
                                : 'All operations write to local SQLite in <2ms, syncing in a background thread every ${store.syncEngine.syncIntervalMinutes} mins • Pending queue: ${store.syncEngine.pendingCount}.',
                            style: AppTypography.metadata,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 210,
                      child: DropdownButtonFormField<int>(
                        initialValue: [0, 5, 10, 15, 30].contains(store.syncEngine.syncIntervalMinutes)
                            ? store.syncEngine.syncIntervalMinutes
                            : 5,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Sync Schedule',
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(value: 5, child: Text('Every 5 mins (Default)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 10, child: Text('Every 10 mins', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 15, child: Text('Every 15 mins', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 30, child: Text('Every 30 mins', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 0, child: Text('Manual Only', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) async {
                          if (val == null) return;
                          store.syncEngine.setSyncIntervalMinutes(val);
                          await ApexScope.of(context).authService.tokenStore.saveSyncIntervalMinutes(val);
                          if (!mounted) return;
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                val == 0
                                    ? 'Cloud sync set to Manual Only.'
                                    : 'Background thread cloud sync scheduled every $val minutes.',
                              ),
                              backgroundColor: AppColors.primaryAccent,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: () async {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Triggering background cloud sync...'),
                            backgroundColor: AppColors.primaryAccent,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                        await store.syncEngine.syncNow();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Cloud sync completed.'),
                            backgroundColor: AppColors.success,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.sync, size: 16),
                      label: const Text('Sync With Cloud Now'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 5. Software Operating Manual Subpage with Search
  Widget _buildSoftwareManualPage() {
    final query = _manualSearchQuery.toLowerCase();

    final List<Map<String, dynamic>> allChapters = [
      {
        'perm': 'pos.access',
        'chapterNum': '1',
        'title': 'Point of Sale (POS) & Real-Time Cash Register',
        'icon': Icons.point_of_sale_outlined,
        'steps': [
          'Step 1. Open Shift before conducting transactions to initialize cash drawer tracking.',
          'Step 2. Search products by name, barcode, or SKU using the instant search input.',
          'Step 3. Switch between 3 responsive view modes: Grid Boxes (Mode 0), Compact Line Items (Mode 1), or 5x5 Adaptive Grid (Mode 2).',
          'Step 4. Smoothly browse categories using the horizontal navigation bar and chevron buttons (< >).',
          'Step 5. Click items to add to the cart. Quantities automatically clamp to available inventory with audio warning alerts.',
          'Step 6. Select Checkout and choose payment method: Cash, Bank Card, or Split (partial cash and partial card).',
          'Step 7. Confirm sale to instantly print/save the Bahrain-compliant tax receipt directly into your configured receipts folder.',
          'Step 8. End of shift: Click Close Shift, count physical cash drawer, and reconcile overage/shortage variance.',
        ],
      },
      {
        'perm': 'inv.view',
        'chapterNum': '2',
        'title': 'Inventory, Catalog & Unified Stock Intake',
        'icon': Icons.inventory_2_outlined,
        'steps': [
          'Step 1. Monitor live catalog stock levels, low-stock threshold alerts, and reorder warnings.',
          'Step 2. Create categories instantly with 0ms optimistic UI (no wait time or screen freezes).',
          'Step 3. Use "Log Stock Movements" for unified inventory intake (purchase receipts, damage, or stock adjustments).',
          'Step 4. Apply Supplier Discounts directly on intake: Apex automatically recalculates net inventory value and effective moving average (AVCO) unit cost.',
          'Step 5. Select Accounting Payment Source from clean dropdown: Cash, Bank, Split, or Supplier Credit.',
          'Step 6. Inspect full vendor details (Contact Person, Company Name, Phone, Email) and click "Edit Supplier Details" to update records at any time.',
        ],
      },
      {
        'perm': 'acc.view_coa',
        'chapterNum': '3',
        'title': 'B2B Tax Invoicing & Multi-Tender Settlements',
        'icon': Icons.receipt_long_outlined,
        'steps': [
          'Step 1. Create commercial tax invoices with Bahrain 10% Standard VAT, Zero-Rated (0%), or Exempt classifications.',
          'Step 2. Invoices generate gapless sequential numbers (INV-YYYY-XXXX) and require at least one valid line item.',
          'Step 3. Instant Search: Type any customer name, invoice number, or memo to filter records in 0ms.',
          'Step 4. Use Google-search style pagination at the bottom to navigate pages and adjust records per page.',
          'Step 5. Settle invoices via "Record Payment / Update Status" with support for Cash, Bank wire, or Split payment tender.',
          'Step 6. Charge invoices directly to an approved Customer Tab for corporate client deferred credit.',
          'Step 7. Switch between all 5 commercial document template families (Apex Modern, Classic Executive, Minimalist Studio, Industrial Compact, Emerald Commercial) and attach itemized hardware specifications.',
          'Step 8. Tax Credit Notes (CN-YYYY-XXXX): Open any Tax Invoice and click "Issue Credit Note" (or switch the Smart View header to Credit Notes) to reverse revenue & Output VAT, optionally restock goods, apply credits to open invoices, or refund Cash/Bank.',
          'Step 9. Estimates & Quotations (EST-YYYY-XXXX): Switch the Smart View header to Estimates to draft commercial quotes with expiry dates, technical specs, and 1-click Convert to Tax Invoice.',
          'Step 10. Delivery Notes & Receipt Vouchers (DN-* / RV-*): Generate price-redacted warehouse Delivery Notes from any Tax Invoice, and issue official Receipt Vouchers with triple signature blocks to record Cash/Bank customer collections.',
        ],
      },
      {
        'perm': 'acc.view_coa',
        'chapterNum': '4',
        'title': 'Purchases, Vendor Credits & Operating Expenses',
        'icon': Icons.shopping_bag_outlined,
        'steps': [
          'Step 1. Record incoming supplier bills on Purchases with item-level VAT treatment (Standard 10%, Zero 0%, Exempt).',
          'Step 2. Enter supplier discounts on purchase bills to maintain strict BHD 3-decimal double-entry balance.',
          'Step 3. Record direct operating expenses by category (Rent, Utilities, Software, Logistics, Marketing, Payroll) without confusing ledger codes.',
          'Step 4. Schedule recurring commitments (e.g. monthly rent, telecom) under Recurring Expenses for automated tracking.',
          'Step 5. Vendor Credits (VC-YYYY-XXXX): Switch to the Vendor Credits tab or click "Issue Vendor Credit" on any Purchase Bill to reduce Accounts Payable (2010), reverse recoverable Input VAT (2110), return stock if needed, or record supplier refunds.',
          'Step 6. Purchase Orders (PO-YYYY-XXXX): Issue non-posting Purchase Orders under the Purchase Orders tab and 1-click Convert to Bill when goods arrive (auto-posting AP and receiving inventory stock).',
          'Step 7. Official Payment Vouchers (PV-YYYY-XXXX): Issue Payment Vouchers from the Payment Vouchers tab to discharge supplier bills or expenses via Cash/Bank with authorized signature PDFs and full void reversal support.',
        ],
      },
      {
        'perm': 'pos.access',
        'chapterNum': '5',
        'title': 'Customer Directory & Credit Tab Governance',
        'icon': Icons.people_outline,
        'steps': [
          'Step 1. Maintain verified commercial client directory with CR numbers, VAT TRNs, and payment terms.',
          'Step 2. Add new customers instantly with optimistic UI (modal closes immediately with background synchronization).',
          'Step 3. Customer Tabs: Monitor outstanding credit balances, assigned credit limits, and aging receivables.',
          'Step 4. Record customer tab payments using Cash or Bank wire with atomic double-entry balance updates.',
        ],
      },
      {
        'perm': 'acc.edit_journal',
        'chapterNum': '6',
        'title': 'Finance, Banking & General Ledger Audit',
        'icon': Icons.account_balance_outlined,
        'steps': [
          'Step 1. Track core executive metrics: Total Revenue, Operating Expenses, Net Operating Profit, and Total Assets.',
          'Step 2. Inspect real-time liquid fund balances for Cash drawers (1010) and Bank deposits (1020).',
          'Step 3. Browse the official Chart of Accounts and click any account row to expand into the Full-Page Account Ledger Hub with running balances and clickable invoice deep-links.',
          'Step 4. Drill down into any ledger line to inspect and review the atomic balanced journal entry.',
          'Step 5. Bank Reconciliation (BR-YYYY-XXXX): Open Banking & Liquid Funds > Bank Reconciliation to upload CSV/OFX bank statements, auto-match statement rows against Bank Ledger (1020), resolve discrepancies to BHD 0.000, lock sessions, and export A4 Audit PDFs.',
          'Step 6. Export comprehensive offline JSON ledger backups at any time from User Settings.',
        ],
      },
      {
        'perm': 'admin.roles',
        'chapterNum': '7',
        'title': 'Administration, Roles & Security Governance',
        'icon': Icons.shield_outlined,
        'steps': [
          'Step 1. Configure custom role colors with 24-bit safety bounds and granular permission toggles for Accountant and Cashier roles.',
          'Step 2. Activate Two-Factor Authentication (TOTP MFA) to safeguard financial operations and account recovery.',
          'Step 3. Invite team members with secure shareable invitation links featuring a one-click copy button.',
          'Step 4. Transfer Company Ownership: Primary Owners can safely delegate company ownership to any active team member.',
          'Step 5. Activity Logs: Inspect human-readable action records and export complete audit trails to UTF-8 BOM CSV files.',
        ],
      },
    ];

    final visibleChapters = allChapters.where((ch) {
      final hasRolePerm = _hasPerm(ch['perm'] as String) || isOwner;
      if (!hasRolePerm) return false;

      if (query.isEmpty) return true;
      final titleMatch = (ch['title'] as String).toLowerCase().contains(query);
      final stepsMatch = (ch['steps'] as List<String>).any((s) => s.toLowerCase().contains(query));
      return titleMatch || stepsMatch;
    }).toList();

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.menu_book, color: AppColors.primaryAccent),
                  const SizedBox(width: 8),
                  Text('Step-by-Step Software Operating Manual', style: AppTypography.sectionHeading),
                  const SizedBox(width: 10),
                  StatusBadge(
                    label: 'Tailored to ${ApexScope.of(context).authService.roles.firstOrNull ?? "Member"}',
                    variant: BadgeVariant.information,
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (ctx) => const Dialog(
                    backgroundColor: Colors.transparent,
                    insetPadding: EdgeInsets.all(24),
                    child: TermsAcceptanceModal(),
                  ),
                ),
                icon: const Icon(Icons.gavel_outlined, size: 16),
                label: const Text('Terms & Legal Compliance'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Step-by-step operating guidelines dynamically tailored strictly to your active permission set.',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: 16),

          // Search Option in Manual Page
          TextField(
            onChanged: (val) => setState(() => _manualSearchQuery = val),
            decoration: const InputDecoration(
              hintText: 'Search manual procedures, chapters, or step instructions...',
              prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
            ),
          ),

          const SizedBox(height: 20),

          if (visibleChapters.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.all(40),
              child: Center(
                child: Column(
                  children: [
                    const Icon(Icons.search_off, size: 48, color: AppColors.mutedText),
                    const SizedBox(height: 10),
                    Text('No manual procedures match "$_manualSearchQuery"', style: AppTypography.cardHeading),
                  ],
                ),
              ),
            ),
          ] else ...[
            ...visibleChapters.map((ch) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _buildManualCard(
                  chapterNum: ch['chapterNum'] as String,
                  title: ch['title'] as String,
                  icon: ch['icon'] as IconData,
                  steps: (ch['steps'] as List<String>).where((s) {
                    if (query.isEmpty) return true;
                    return (ch['title'] as String).toLowerCase().contains(query) || s.toLowerCase().contains(query);
                  }).toList(),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildManualCard({
    required String chapterNum,
    required String title,
    required IconData icon,
    required List<String> steps,
  }) {
    return AppCard(
      title: 'Chapter $chapterNum: $title',
      action: Icon(icon, size: 20, color: AppColors.primaryAccent),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: steps.map((st) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.arrow_right, size: 20, color: AppColors.primaryAccent),
                const SizedBox(width: 6),
                Expanded(child: Text(st, style: AppTypography.body)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
