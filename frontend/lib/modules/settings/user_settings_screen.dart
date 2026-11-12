import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/platform_helper.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/status_badge.dart';

/// User Settings Screen organized into dedicated subpages/tabs:
/// 1. User Profile: Edit name, profile photo/initials, contact details.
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
    }
  }

  // Invoice Settings State
  String _selectedTemplate = 'Standard Minimalist';
  bool _hasLogo = false;
  String? _uploadedLogoName;
  int _activeTabIndex = 0;
  bool _useCustomFolder = false;
  final _customFolderCtrl = TextEditingController();
  final _invoiceHeaderNoteCtrl = TextEditingController(text: 'Thank you for your business with Apex Commercial Trading.');
  final _invoiceTermsCtrl = TextEditingController(text: 'Payment due upon receipt unless on an approved Customer Tab.');

  // Manual Search Query
  String _manualSearchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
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
                const Tab(icon: Icon(Icons.menu_book_outlined, size: 18), text: 'Operating Manual'),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Subpages Viewport (naturally expands without clipping at 760px)
          if (_activeTabIndex == 0)
            _buildUserProfilePage()
          else if (_activeTabIndex == 1)
            _buildCompanySettingsPage()
          else if (_activeTabIndex == 2)
            _buildInvoiceSettingsPage()
          else
            _buildSoftwareManualPage(),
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
                          radius: 36,
                          backgroundColor: _avatarColor,
                          child: Text(
                            _nameCtrl.text.trim().isNotEmpty
                                ? _nameCtrl.text.trim().split(' ').map((n) => n[0]).take(2).join()
                                : 'AD',
                            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                          ),
                        ),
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
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_nameCtrl.text, style: AppTypography.sectionHeading.copyWith(fontSize: 18)),
                        const SizedBox(height: 2),
                        Text(_jobTitleCtrl.text, style: AppTypography.bodySecondary),
                        const SizedBox(height: 6),
                        Row(
                          children: [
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
                      ],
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
                        decoration: const InputDecoration(labelText: 'Company Phone *', hintText: '+971 4 312 3456'),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _compEmailCtrl,
                        decoration: const InputDecoration(labelText: 'Company General Email *', hintText: 'contact@apextrading.com'),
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
                            decoration: const InputDecoration(labelText: 'Select Invoice Template (5 Available) *'),
                            items: const [
                              DropdownMenuItem(value: 'Standard Minimalist', child: Text('1. Standard Minimalist (Clean Accent)')),
                              DropdownMenuItem(value: 'Modern Corporate', child: Text('2. Modern Corporate (Dark Banner)')),
                              DropdownMenuItem(value: 'Classic Professional', child: Text('3. Classic Professional (Formal Grid)')),
                              DropdownMenuItem(value: 'Compact Thermal', child: Text('4. Compact Thermal (Dense Layout)')),
                              DropdownMenuItem(value: 'Clean Studio', child: Text('5. Clean Studio (Refined Minimal)')),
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
                            decoration: const InputDecoration(labelText: 'Default Payment Terms & Bank Wire Instructions'),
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
                  title: 'Live Invoice Preview',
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

    return Container(
      padding: EdgeInsets.all(isCompact ? 12 : 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isClassic ? const Color(0xFF0F172A) : AppColors.border, width: isClassic ? 1.5 : 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Banner / Header based on Template
          if (isDarkBanner) ...[
            Container(
              padding: const EdgeInsets.all(12),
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
                    Text(
                      _compNameCtrl.text.toUpperCase(),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 0.8),
                    ),
                  const Text('TAX INVOICE', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12)),
                ],
              ),
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                  // User requirement: If they don't give their logo, just add their company name in bold there itself!
                  Text(
                    _compNameCtrl.text.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF0F172A),
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
                Text(
                  'TAX INVOICE',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isClassic ? const Color(0xFF0F172A) : AppColors.primaryAccent,
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 8),

          Text('CR: ${_crCtrl.text} • TRN: ${_vatCtrl.text}', style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
          Text('Address: ${_addressCtrl.text}', style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),

          const SizedBox(height: 12),

          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(4)),
            child: Text(_invoiceHeaderNoteCtrl.text, style: const TextStyle(fontSize: 10, color: Color(0xFF334155))),
          ),

          const SizedBox(height: 12),

          // Sample line items
          Table(
            children: const [
              TableRow(children: [
                Text('Specialty Roasting Blend', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                Text('3 pcs', textAlign: TextAlign.right, style: TextStyle(fontSize: 11)),
                Text('16.500 BHD', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
              ]),
            ],
          ),

          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 8),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Text('Total Payable (10% VAT):', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
              Text('18.150 BHD', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.primaryAccent)),
            ],
          ),

          const SizedBox(height: 12),
          Text('Terms: ${_invoiceTermsCtrl.text}', style: const TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
          const SizedBox(height: 4),
          Builder(builder: (ctx) {
            final storeFolder = ApexScope.of(ctx).apexStore.posReceiptsFolder;
            final displayFolder = _useCustomFolder && _customFolderCtrl.text.trim().isNotEmpty
                ? _customFolderCtrl.text.trim()
                : (storeFolder.isNotEmpty ? storeFolder : 'Documents\\Apex\\Receipts\\');
            return Text(
              'Saved To: $displayFolder',
              style: const TextStyle(fontSize: 9, color: Color(0xFF94A3B8)),
            );
          }),
        ],
      ),
    );
  }

  // 4. Software Operating Manual Subpage with Search
  Widget _buildSoftwareManualPage() {
    final query = _manualSearchQuery.toLowerCase();

    final List<Map<String, dynamic>> allChapters = [
      {
        'perm': 'pos.access',
        'chapterNum': '1',
        'title': 'Point of Sale (POS) Operating Steps',
        'icon': Icons.point_of_sale_outlined,
        'steps': [
          'Step 1. Search products by name or SKU using the top search bar.',
          'Step 2. Toggle between the 3 view modes: Mode 0 (Grid Boxes), Mode 1 (Compact Lines), or Mode 2 (Adaptive 5x5 Grid).',
          'Step 3. Smoothly navigate categories using the left (<) and right (>) chevron buttons on the category bar.',
          'Step 4. Add items to the cart and adjust quantities directly using the +/- controls.',
          'Step 5. Click "Checkout" and specify the payment method: Cash or Bank / Card.',
          'Step 6. Confirm sale to generate compliant Tax Receipt and archive to your configured invoice folder.',
        ],
      },
      {
        'perm': 'inv.view',
        'chapterNum': '2',
        'title': 'Inventory & Stock Movement Steps',
        'icon': Icons.inventory_2_outlined,
        'steps': [
          'Step 1. Monitor live stock levels and reorder reminders on the Inventory Catalog tab.',
          'Step 2. Open Stock Movement History to inspect incoming vendor receipts and adjustments.',
          'Step 3. Search stock movements by vendor, reference, or item name using the search bar.',
          'Step 4. Click any Supplier name row to view full Vendor Details (Contact Person, Company Name, Phone, and Email).',
          'Step 5. Edit or delete products and stock movements within 3 days directly from the action icons.',
        ],
      },
      {
        'perm': 'acc.view_coa',
        'chapterNum': '3',
        'title': 'Purchases & Operating Expenses Workflow',
        'icon': Icons.receipt_long_outlined,
        'steps': [
          'Step 1. Record incoming supplier bills on the Purchases page to automatically log inventory expenses.',
          'Step 2. On the Expenses page, record direct operating expenses by specifying category, description, and payment source (Bank or Cash).',
          'Step 3. Switch to the "Recurring Expenses" subpage to inspect scheduled monthly expenses (Rent, Utilities, Telecom, Payroll).',
          'Step 4. Edit or delete purchase bills and operating expenses within 3 days with complete audit logging.',
          'Step 5. Click "Process Due Expenses" to automatically post due recurring expenses directly into the General Ledger.',
        ],
      },
      {
        'perm': 'acc.edit_journal',
        'chapterNum': '4',
        'title': 'Finance, Banking & Ledgers',
        'icon': Icons.account_balance_outlined,
        'steps': [
          'Step 1. Review the 4 core executive metrics (Revenue, Operating Expenses, Net Profit, Business Assets) on Financial Overview.',
          'Step 2. Open Banking & Liquid Funds to inspect real-time Bank balances, Cash drawers, and custom liquid funds.',
          'Step 3. Inspect individual ledger T-accounts on Accounts & Ledgers (identified by ACC-xxxx code).',
          'Step 4. Create new ledger accounts using "+ Create Ledger Account".',
          'Step 5. Click any transaction in a ledger subpage to immediately open and edit that specific Journal Entry.',
        ],
      },
      {
        'perm': 'admin.roles',
        'chapterNum': '5',
        'title': 'Administration, Roles & Member Governance',
        'icon': Icons.shield_outlined,
        'steps': [
          'Step 1. Access Roles & Permissions to assign custom color tags and granular security privileges.',
          'Step 2. All new members receive the "Default Member" role with zero permissions until configured by an Owner.',
          'Step 3. Configure 3-day edit override permissions for sensitive operations.',
          'Step 4. Audit all sensitive administrative operations in the real-time Activity Logs.',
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
                    label: 'Tailored to ${ApexScope.of(context).authService.roles.firstOrNull ?? 'Member'}',
                    variant: BadgeVariant.information,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Step-by-step operating guidelines dynamically tailored strictly to your active permission set.',
            style: AppTypography.bodySecondary,
          ),
          const SizedBox(height: 16),

          // User Requirement: Search Option in Manual Page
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
