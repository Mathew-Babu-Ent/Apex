import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';

/// Shared dialog for creating or editing a `PartyModel` across Receivables & Payables.
/// Enforces single counterparty identity with dual Customer/Supplier relationships
/// and multi-signal duplicate detection before creating new Party records.
class PartyFormDialog extends StatefulWidget {
  final PartyModel? existingParty;
  final bool defaultIsCustomer;
  final bool defaultIsSupplier;
  final VoidCallback? onSaved;

  const PartyFormDialog({
    super.key,
    this.existingParty,
    this.defaultIsCustomer = false,
    this.defaultIsSupplier = false,
    this.onSaved,
  });

  static Future<PartyModel?> show(
    BuildContext context, {
    PartyModel? existingParty,
    bool defaultIsCustomer = false,
    bool defaultIsSupplier = false,
    VoidCallback? onSaved,
  }) {
    return showDialog<PartyModel?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PartyFormDialog(
        existingParty: existingParty,
        defaultIsCustomer: defaultIsCustomer,
        defaultIsSupplier: defaultIsSupplier,
        onSaved: onSaved,
      ),
    );
  }

  @override
  State<PartyFormDialog> createState() => _PartyFormDialogState();
}

class _PartyFormDialogState extends State<PartyFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _emailCtrl;
  late TextEditingController _crCtrl;
  late TextEditingController _vatCtrl;
  late TextEditingController _addressCtrl;
  late TextEditingController _notesCtrl;
  late TextEditingController _creditLimitCtrl;

  late String _partyType; // INDIVIDUAL | COMPANY
  late bool _isCustomer;
  late bool _isSupplier;
  late String _custPaymentTerms;
  late String _supPaymentTerms;
  late bool _allowCredit;
  late bool _allowTab;

  bool _isSaving = false;
  bool _checkingDupes = false;
  bool _confirmedSeparateDespiteMatch = false;
  List<PartyDuplicateMatchModel> _duplicateMatches = const [];
  Timer? _debounce;

  static const _termsOptions = ['Due on Receipt', 'Net 15', 'Net 30', 'Net 45', 'Net 60', 'Net 90'];

  @override
  void initState() {
    super.initState();
    final p = widget.existingParty;
    _partyType = p?.partyType ?? 'COMPANY';
    _isCustomer = p?.isCustomer ?? widget.defaultIsCustomer;
    _isSupplier = p?.isSupplier ?? widget.defaultIsSupplier;
    if (!_isCustomer && !_isSupplier) _isCustomer = true;

    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _phoneCtrl = TextEditingController(text: p?.phone ?? '');
    _emailCtrl = TextEditingController(text: p?.email ?? '');
    _crCtrl = TextEditingController(text: p?.crNumber ?? '');
    _vatCtrl = TextEditingController(text: p?.vatNumber ?? '');
    _addressCtrl = TextEditingController(text: p?.address ?? '');
    _notesCtrl = TextEditingController(text: p?.notes ?? '');
    _creditLimitCtrl = TextEditingController(
      text: (p?.customerProfile?.creditLimit ?? 0.0) > 0
          ? p!.customerProfile!.creditLimit.toStringAsFixed(3)
          : '',
    );

    _custPaymentTerms = _normalizeTerms(p?.customerProfile?.paymentTerms);
    _supPaymentTerms = _normalizeTerms(p?.supplierProfile?.paymentTerms);
    _allowCredit = p?.customerProfile?.allowCredit ?? true;
    _allowTab = p?.customerProfile?.allowTab ?? false;
  }

  String _normalizeTerms(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'Net 30';
    if (raw == 'NET_30') return 'Net 30';
    if (raw == 'DUE_ON_RECEIPT') return 'Due on Receipt';
    return _termsOptions.contains(raw) ? raw : 'Net 30';
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _crCtrl.dispose();
    _vatCtrl.dispose();
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    _creditLimitCtrl.dispose();
    super.dispose();
  }

  void _scheduleDuplicateCheck() {
    if (widget.existingParty != null) return;
    _confirmedSeparateDespiteMatch = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _runDuplicateCheck);
  }

  Future<List<PartyDuplicateMatchModel>> _runDuplicateCheck() async {
    if (!mounted) return const [];
    final name = _nameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    final cr = _crCtrl.text.trim();
    final vat = _vatCtrl.text.trim();
    if (name.length < 2 && phone.length < 5 && email.length < 4 && cr.isEmpty && vat.isEmpty) {
      if (_duplicateMatches.isNotEmpty) setState(() => _duplicateMatches = const []);
      return const [];
    }

    setState(() => _checkingDupes = true);
    final store = ApexScope.of(context).apexStore;
    final matches = await store.checkDuplicateParties(
      name: name,
      phone: phone,
      email: email,
      crNumber: cr,
      vatNumber: vat,
      excludePartyId: widget.existingParty?.id,
    );
    if (!mounted) return const [];
    setState(() {
      _checkingDupes = false;
      _duplicateMatches = matches;
    });
    return matches;
  }

  Future<void> _linkToExistingMatch(PartyDuplicateMatchModel match) async {
    setState(() => _isSaving = true);
    final store = ApexScope.of(context).apexStore;
    final messenger = ScaffoldMessenger.of(context);

    final bool needCust = _isCustomer && !match.isCustomer;
    final bool needSup = _isSupplier && !match.isSupplier;

    if (!needCust && !needSup) {
      final res = await store.updateParty(match.id, _buildPayload(forUpdate: true));
      if (!mounted) return;
      setState(() => _isSaving = false);
      if (res.success) {
        widget.onSaved?.call();
        Navigator.pop(context, res.party);
        messenger.showSnackBar(
          SnackBar(content: Text('Updated existing party "${match.name}".'), backgroundColor: AppColors.success),
        );
      } else {
        messenger.showSnackBar(SnackBar(content: Text(res.message), backgroundColor: AppColors.danger));
      }
      return;
    }

    ({bool success, String message, PartyModel? party})? lastRes;
    if (needCust) {
      lastRes = await store.linkPartyRole(match.id, {
        'role': 'CUSTOMER',
        'customerProfile': {
          'creditLimit': double.tryParse(_creditLimitCtrl.text.trim()) ?? 0.0,
          'paymentTerms': _custPaymentTerms,
          'allowCredit': _allowCredit,
          'allowTab': _allowTab,
        },
      });
    }
    if (needSup) {
      lastRes = await store.linkPartyRole(match.id, {
        'role': 'SUPPLIER',
        'supplierProfile': {
          'paymentTerms': _supPaymentTerms,
        },
      });
    }

    if (!mounted) return;
    setState(() => _isSaving = false);
    if (lastRes?.success == true) {
      widget.onSaved?.call();
      Navigator.pop(context, lastRes?.party);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Linked selected relationship(s) to "${match.name}" with automatic sub-ledger.'),
          backgroundColor: AppColors.success,
        ),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(lastRes?.message ?? 'Failed to link existing party.'), backgroundColor: AppColors.danger),
      );
    }
  }

  Map<String, dynamic> _buildPayload({bool forUpdate = false}) {
    return {
      'name': _nameCtrl.text.trim(),
      'partyType': _partyType,
      'phone': _phoneCtrl.text.trim(),
      'email': _emailCtrl.text.trim(),
      'crNumber': _crCtrl.text.trim(),
      'vatNumber': _vatCtrl.text.trim(),
      'address': _addressCtrl.text.trim(),
      'notes': _notesCtrl.text.trim(),
      'isCustomer': _isCustomer,
      'isSupplier': _isSupplier,
      if (_isCustomer)
        'customerProfile': {
          'creditLimit': double.tryParse(_creditLimitCtrl.text.trim()) ?? 0.0,
          'paymentTerms': _custPaymentTerms,
          'allowCredit': _allowCredit,
          'allowTab': _allowTab,
        },
      if (_isSupplier)
        'supplierProfile': {
          'paymentTerms': _supPaymentTerms,
        },
    };
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!_isCustomer && !_isSupplier) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select at least Customer or Supplier relationship.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final store = ApexScope.of(context).apexStore;
    final messenger = ScaffoldMessenger.of(context);

    // Run blocking duplicate detection on create unless user explicitly clicked "Create Separate Party Anyway"
    if (widget.existingParty == null && !_confirmedSeparateDespiteMatch) {
      final matches = await _runDuplicateCheck();
      if (!mounted) return;
      if (matches.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Potential existing party match found. Review the highlighted banner below.'),
            backgroundColor: AppColors.warning,
          ),
        );
        return;
      }
    }

    setState(() => _isSaving = true);
    final res = widget.existingParty != null
        ? await store.updateParty(widget.existingParty!.id, _buildPayload(forUpdate: true))
        : await store.createParty(_buildPayload());

    if (!mounted) return;
    setState(() => _isSaving = false);

    if (res.success) {
      widget.onSaved?.call();
      Navigator.pop(context, res.party);
      messenger.showSnackBar(
        SnackBar(content: Text(res.message), backgroundColor: AppColors.success),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(res.message), backgroundColor: AppColors.danger),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existingParty != null;

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEditing ? 'Edit Shared Party' : 'Add Party (Customer / Supplier)',
                          style: AppTypography.cardHeading.copyWith(fontSize: 18),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'One counterparty identity with automatic Customer AR & Supplier AP sub-ledgers.',
                          style: AppTypography.metadata,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Party Type (Individual vs Company)
                      Text('Party Type', style: AppTypography.tableHeader),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'COMPANY', label: Text('Company'), icon: Icon(Icons.business, size: 16)),
                          ButtonSegment(value: 'INDIVIDUAL', label: Text('Individual'), icon: Icon(Icons.person_outline, size: 16)),
                        ],
                        selected: {_partyType},
                        onSelectionChanged: (sel) => setState(() => _partyType = sel.first),
                      ),
                      const SizedBox(height: 16),

                      // 2. Identity & Contact Details
                      TextFormField(
                        controller: _nameCtrl,
                        onChanged: (_) => _scheduleDuplicateCheck(),
                        decoration: InputDecoration(
                          labelText: _partyType == 'COMPANY' ? 'Legal / Business Name *' : 'Full Name *',
                          hintText: 'e.g. ABC Trading W.L.L.',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _phoneCtrl,
                              onChanged: (_) => _scheduleDuplicateCheck(),
                              decoration: const InputDecoration(labelText: 'Phone Number', hintText: '+973 3300 1234'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _emailCtrl,
                              onChanged: (_) => _scheduleDuplicateCheck(),
                              decoration: const InputDecoration(labelText: 'Email Address', hintText: 'accounts@company.bh'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _crCtrl,
                              onChanged: (_) => _scheduleDuplicateCheck(),
                              decoration: const InputDecoration(labelText: 'CR Number', hintText: '12345-1'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _vatCtrl,
                              onChanged: (_) => _scheduleDuplicateCheck(),
                              decoration: const InputDecoration(labelText: 'VAT Number (TRN)', hintText: '20000...'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _addressCtrl,
                        decoration: const InputDecoration(labelText: 'Address'),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _notesCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(labelText: 'Notes'),
                      ),

                      // Live Duplicate Detection Alert
                      if (_checkingDupes)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Row(
                            children: [
                              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                              SizedBox(width: 8),
                              Text('Checking for existing party records...', style: TextStyle(fontSize: 12)),
                            ],
                          ),
                        ),
                      if (_duplicateMatches.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.warningLight,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.warning),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Possible Existing Party Match Found',
                                      style: AppTypography.cardHeading.copyWith(fontSize: 13.5, color: AppColors.warning),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Avoid duplicate identity records by linking this relationship to the matching Party:',
                                style: AppTypography.metadata.copyWith(color: AppColors.primaryText),
                              ),
                              const SizedBox(height: 8),
                              ..._duplicateMatches.take(2).map((m) {
                                final rolesLabel = [
                                  if (m.isCustomer) 'Customer',
                                  if (m.isSupplier) 'Supplier',
                                ].join(' & ');
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(m.name, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                                            const SizedBox(height: 2),
                                            Text(
                                              'Current Role(s): ${rolesLabel.isEmpty ? "None" : rolesLabel}  •  Matched: ${m.matchReasons.join(", ")}',
                                              style: AppTypography.metadata.copyWith(fontSize: 11),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton(
                                        onPressed: _isSaving ? null : () => _linkToExistingMatch(m),
                                        child: Text(
                                          (_isCustomer && !m.isCustomer) && (_isSupplier && !m.isSupplier)
                                              ? 'Add Roles & Use'
                                              : (_isCustomer && !m.isCustomer)
                                                  ? 'Add Customer Role'
                                                  : (_isSupplier && !m.isSupplier)
                                                      ? 'Add Supplier Role'
                                                      : 'Use Existing',
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed: () => setState(() => _confirmedSeparateDespiteMatch = true),
                                  child: Text(
                                    _confirmedSeparateDespiteMatch
                                        ? 'Confirmed: Create New Separate Party'
                                        : 'Create Separate Party Anyway',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 20),
                      const Divider(color: AppColors.borderSubtle),
                      const SizedBox(height: 14),

                      // 3. Relationships
                      Text('Business Relationships', style: AppTypography.tableHeader),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: CheckboxListTile(
                              value: _isCustomer,
                              onChanged: (v) => setState(() => _isCustomer = v ?? false),
                              title: const Text('Customer (Receivable)'),
                              subtitle: const Text('AR 1200 Sub-Ledger', style: TextStyle(fontSize: 11)),
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                          Expanded(
                            child: CheckboxListTile(
                              value: _isSupplier,
                              onChanged: (v) => setState(() => _isSupplier = v ?? false),
                              title: const Text('Supplier (Payable)'),
                              subtitle: const Text('AP 2010 Sub-Ledger', style: TextStyle(fontSize: 11)),
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ],
                      ),

                      if (_isCustomer) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Customer Profile Settings', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _creditLimitCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Credit Limit (BHD)', hintText: '0.000'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      value: _custPaymentTerms,
                                      decoration: const InputDecoration(labelText: 'Payment Terms'),
                                      items: _termsOptions
                                          .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                          .toList(),
                                      onChanged: (v) {
                                        if (v != null) setState(() => _custPaymentTerms = v);
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: SwitchListTile(
                                      value: _allowCredit,
                                      onChanged: (v) => setState(() => _allowCredit = v),
                                      title: const Text('Allow Credit Invoices', style: TextStyle(fontSize: 13)),
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                  Expanded(
                                    child: SwitchListTile(
                                      value: _allowTab,
                                      onChanged: (v) => setState(() => _allowTab = v),
                                      title: const Text('Allow Running Tab', style: TextStyle(fontSize: 13)),
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (_isSupplier) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Supplier Profile Settings', style: AppTypography.cardHeading.copyWith(fontSize: 13.5)),
                              const SizedBox(height: 10),
                              DropdownButtonFormField<String>(
                                value: _supPaymentTerms,
                                decoration: const InputDecoration(labelText: 'Supplier Payment Terms'),
                                items: _termsOptions
                                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setState(() => _supPaymentTerms = v);
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _submit,
                    icon: _isSaving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check, size: 17),
                    label: Text(isEditing ? 'Save Changes' : 'Save Party'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
