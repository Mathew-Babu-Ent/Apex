import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/sync/data_refresh_notifier.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_table_pagination.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../onboarding/month1_onboarding_dialog.dart';

/// Inventory, Supplier & Stock Valuation Control Screen:
/// - Single unified "Log Stock Movement" modal (create product inline OR log existing product intake/adjustment).
/// - Live keystroke SKU format (company-configurable prefix, default PR-XXX) and duplicate validation.
/// - Atomic Double-Entry Accounting (Cash 1010 / Bank 1020 / Split / AP Credit 2010 <-> Inventory 1300).
/// - Real OS File Explorer bill/receipt attachments, live Category management, and Reorder Reminder dates.
/// - Accounting-safe Edit & Delete actions on Stock Movement History.
class InventoryScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const InventoryScreen({super.key, this.onNavigate});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _searchQuery = '';
  DateTimeRange? _dateRange;
  String _selectedCategoryFilter = 'All';
  bool _lowStockOnly = false;
  int _catalogPage = 1;
  int _catalogPageSize = 15;
  int _movementPage = 1;
  int _movementPageSize = 15;
  bool _triggeredInitialLoad = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_triggeredInitialLoad) {
      _triggeredInitialLoad = true;
      final store = ApexScope.of(context).apexStore;
      if (store.products.isEmpty && !store.isLoadingInventory) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) store.loadProductsAndInventory();
        });
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showFeedback(bool success, String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // =========================================================================
  // 1. CREATE CATEGORY & SKU FORMAT DIALOGS
  // =========================================================================

  void _openCreateCategoryDialog({void Function(ProductCategoryModel)? onCreated}) {
    final store = ApexScope.of(context).apexStore;
    final nameCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Product Category'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Categories help organize your catalog and filter stock levels.',
                style: AppTypography.metadata,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Category Name *',
                  hintText: 'e.g. Electronics, Beverages, Packaging',
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final trimmed = nameCtrl.text.trim();
              if (trimmed.length < 2) {
                _showFeedback(false, 'Category name must be at least 2 characters.');
                return;
              }
              Navigator.pop(ctx);
              _showFeedback(true, 'Category "$trimmed" created.');
              store.createCategory(trimmed).then((res) {
                if (res.success && res.category != null) {
                  onCreated?.call(res.category!);
                } else if (!res.success) {
                  _showFeedback(false, res.message);
                }
              });
            },
            child: const Text('Create Category'),
          ),
        ],
      ),
    );
  }

  void _openSkuFormatDialog() {
    final auth = ApexScope.of(context).authService;
    final currentPrefix = auth.currentCompany?.skuPrefix ?? 'PR';
    final prefixCtrl = TextEditingController(text: currentPrefix);
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final clean = prefixCtrl.text.trim().toUpperCase();
          final isValid = RegExp(r'^[A-Z]{2,6}$').hasMatch(clean);
          return AlertDialog(
            title: const Text('Configure SKU Code Format'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'All newly added SKUs must follow PREFIX-XXX (2 to 6 uppercase letters + hyphen + at least 3 digits).',
                    style: AppTypography.metadata,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: prefixCtrl,
                    textCapitalization: TextCapitalization.characters,
                    onChanged: (_) => setModalState(() {}),
                    decoration: InputDecoration(
                      labelText: 'SKU Prefix *',
                      hintText: 'PR',
                      errorText: isValid ? null : 'Enter 2 to 6 letters only (e.g. PR, SKU, ITM)',
                      helperText: isValid ? 'Required format: $clean-XXX (e.g. $clean-001)' : null,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: (!isValid || isSaving)
                    ? null
                    : () async {
                        setModalState(() => isSaving = true);
                        final res = await auth.updateCompanySettings(skuPrefix: clean);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _showFeedback(
                          res.success,
                          res.success
                              ? 'SKU format updated to $clean-XXX.'
                              : (res.error ?? 'Failed to update SKU format.'),
                        );
                      },
                child: Text(isSaving ? 'Saving...' : 'Save Format'),
              ),
            ],
          );
        },
      ),
    );
  }

  // =========================================================================
  // 2. UNIFIED "LOG STOCK MOVEMENT" MODAL (New Product OR Existing Stock)
  // =========================================================================

  String _suggestNextSku(List<ProductModel> products, String prefix) {
    final regex = RegExp('^${RegExp.escape(prefix)}-(\\d+)\$');
    int maxNum = 0;
    for (final p in products) {
      final m = regex.firstMatch(p.sku.toUpperCase());
      if (m != null) {
        final n = int.tryParse(m.group(1)!) ?? 0;
        if (n > maxNum) maxNum = n;
      }
    }
    return '$prefix-${(maxNum + 1).toString().padLeft(3, '0')}';
  }

  void _openUnifiedStockLogModal({ProductModel? preselectedProduct}) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final company = scope.authService.currentCompany ??
        CompanyModel(
          id: '',
          name: 'Apex',
          legalName: 'Apex',
          crNumber: '',
          vatNumber: '',
          currency: 'BHD',
          email: '',
          phone: '',
          address: '',
          skuPrefix: 'PR',
        );

    bool isNewProductMode = preselectedProduct == null && store.products.isEmpty
        ? true
        : preselectedProduct == null;

    // Existing product movement state
    ProductModel? selectedProduct = preselectedProduct ??
        (store.products.isNotEmpty ? store.products.first : null);
    String existingActionType = 'PURCHASE_RECEIPT'; // PURCHASE_RECEIPT | MANUAL_ADJUSTMENT | DAMAGE_LOSS

    // Shared controllers
    final qtyCtrl = TextEditingController();
    final unitCostCtrl = TextEditingController(
      text: selectedProduct != null ? selectedProduct.purchaseCost.toStringAsFixed(3) : '',
    );
    final sellPriceCtrl = TextEditingController();
    final newCountCtrl = TextEditingController(
      text: selectedProduct != null ? selectedProduct.stockQuantity.toString() : '',
    );
    final skuCtrl = TextEditingController(
      text: _suggestNextSku(store.products, company.skuPrefix),
    );
    final nameCtrl = TextEditingController();
    final descriptionCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: 'pcs');
    final thresholdCtrl = TextEditingController();
    final discountCtrl = TextEditingController();
    final referenceCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    String? selectedCategoryId =
        store.productCategories.isNotEmpty ? store.productCategories.first.id : null;
    DateTime? remindAtDate = selectedProduct?.remindAt;

    // Supplier selection: null = none/manual inline, supplier.id = existing, '__NEW__' = inline create
    String supplierSelection = store.suppliers.isNotEmpty ? store.suppliers.first.id : '__NEW__';
    final supCompanyCtrl = TextEditingController();
    final supContactCtrl = TextEditingController();
    final supPhoneCtrl = TextEditingController();
    final supEmailCtrl = TextEditingController();

    // Payment / Accounting state
    String paymentMethod = 'CASH'; // CASH | BANK | SPLIT | CREDIT
    final cashSplitCtrl = TextEditingController(text: '0.000');
    final bankSplitCtrl = TextEditingController(text: '0.000');

    // Attachment state
    PickedAttachmentFile? pickedFile;
    bool isSubmitting = false;

    void syncSplitDefaults(double totalCost) {
      if (paymentMethod == 'SPLIT') {
        final half = (totalCost / 2).toStringAsFixed(3);
        final rem = (totalCost - double.parse(half)).toStringAsFixed(3);
        cashSplitCtrl.text = half;
        bankSplitCtrl.text = rem;
      }
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final qtyVal = double.tryParse(qtyCtrl.text.trim()) ?? 0;
          final costVal = double.tryParse(unitCostCtrl.text.trim()) ?? 0;
          final discountVal = double.tryParse(discountCtrl.text.trim()) ?? 0;
          final grossCost = qtyVal * costVal;
          final totalCost = (grossCost - discountVal).clamp(0.0, 9999999.0);

          // Live SKU Validation (0ms instant keystroke check)
          final normalizedSku = skuCtrl.text.trim().toUpperCase();
          String? skuError;
          if (isNewProductMode) {
            if (normalizedSku.isEmpty) {
              skuError = 'SKU is required (${company.skuFormatHint}).';
            } else if (!company.isValidSku(normalizedSku)) {
              skuError = 'Must match format ${company.skuFormatHint}.';
            } else if (store.products.any((p) => p.sku.toUpperCase() == normalizedSku)) {
              skuError = 'SKU "$normalizedSku" already exists in your catalog.';
            }
          }

          final showPaymentBox = (isNewProductMode && qtyVal > 0 && grossCost > 0) ||
              (!isNewProductMode && existingActionType == 'PURCHASE_RECEIPT' && grossCost > 0);
          final needsPayment = showPaymentBox && totalCost > 0;

          String? discountError;
          if (showPaymentBox && (discountVal < 0 || discountVal > grossCost)) {
            discountError = 'Cannot exceed BHD ${grossCost.toStringAsFixed(3)}';
          }

          String? splitError;
          if (needsPayment && paymentMethod == 'SPLIT') {
            final c = double.tryParse(cashSplitCtrl.text.trim()) ?? -1;
            final b = double.tryParse(bankSplitCtrl.text.trim()) ?? -1;
            if (c < 0 || b < 0) {
              splitError = 'Amounts cannot be negative.';
            } else if ((c + b - totalCost).abs() > 0.002) {
              splitError =
                  'Cash (${c.toStringAsFixed(3)}) + Bank (${b.toStringAsFixed(3)}) must equal BHD ${totalCost.toStringAsFixed(3)}';
            }
          }

          final canSubmit = !isSubmitting &&
              discountError == null &&
              (isNewProductMode
                  ? (nameCtrl.text.trim().length >= 2 && skuError == null && splitError == null)
                  : (selectedProduct != null && splitError == null));

          return Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            backgroundColor: AppColors.surface,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Header
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Log Stock Movement', style: AppTypography.sectionHeading),
                            Text(
                              'Creates products, updates inventory & posts balanced double-entry accounting.',
                              style: AppTypography.metadata,
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppColors.borderSubtle),

                  // Scrollable Form Body
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Mode Switch: New Product vs Existing Product
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.add_box_outlined, size: 16),
                                label: Text('New Product & Initial Stock'),
                              ),
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.inventory_outlined, size: 16),
                                label: Text('Existing Product Movement'),
                              ),
                            ],
                            selected: {isNewProductMode},
                            onSelectionChanged: (sel) {
                              setModalState(() {
                                isNewProductMode = sel.first;
                                if (!isNewProductMode &&
                                    selectedProduct == null &&
                                    store.products.isNotEmpty) {
                                  selectedProduct = store.products.first;
                                  unitCostCtrl.text =
                                      selectedProduct!.purchaseCost.toStringAsFixed(3);
                                  newCountCtrl.text = selectedProduct!.stockQuantity.toString();
                                }
                              });
                            },
                          ),
                          const SizedBox(height: 18),

                          // 2. Product Details Section
                          if (isNewProductMode) ...[
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextField(
                                    controller: nameCtrl,
                                    onChanged: (_) => setModalState(() {}),
                                    decoration: const InputDecoration(
                                      labelText: 'Product Name *',
                                      hintText: 'e.g. Organic Arabica Beans 1kg',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: skuCtrl,
                                    textCapitalization: TextCapitalization.characters,
                                    onChanged: (_) => setModalState(() {}),
                                    decoration: InputDecoration(
                                      labelText: 'SKU Code *',
                                      hintText: '${company.skuPrefix}-001',
                                      errorText: skuError,
                                      errorMaxLines: 2,
                                      helperText: skuError == null ? company.skuFormatHint : null,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: descriptionCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Technical Specifications / Details',
                                hintText: 'e.g. AMD Ryzen 5 7535HS | 16GB DDR5',
                                helperText: 'Specs auto-populate onto invoice lines when this item is selected.',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: DropdownButtonFormField<String?>(
                                    isExpanded: true,
                                    initialValue: store.productCategories
                                            .any((c) => c.id == selectedCategoryId)
                                        ? selectedCategoryId
                                        : null,
                                    decoration: const InputDecoration(labelText: 'Category'),
                                    items: [
                                      const DropdownMenuItem<String?>(
                                        value: null,
                                        child: Text('Uncategorized'),
                                      ),
                                      ...store.productCategories.map(
                                        (c) => DropdownMenuItem<String?>(
                                          value: c.id,
                                          child: Text(c.name),
                                        ),
                                      ),
                                    ],
                                    onChanged: (val) =>
                                        setModalState(() => selectedCategoryId = val),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    _openCreateCategoryDialog(
                                      onCreated: (cat) {
                                        setModalState(() => selectedCategoryId = cat.id);
                                      },
                                    );
                                  },
                                  icon: const Icon(Icons.add, size: 16),
                                  label: const Text('New Category'),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: unitCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Unit',
                                      hintText: 'pcs, kg, box',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: qtyCtrl,
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) {
                                      setModalState(() {
                                        final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                                        final c = double.tryParse(unitCostCtrl.text.trim()) ?? 0;
                                        final d = double.tryParse(discountCtrl.text.trim()) ?? 0;
                                        syncSplitDefaults((q * c - d).clamp(0.0, 9999999.0));
                                      });
                                    },
                                    decoration: const InputDecoration(
                                      labelText: 'Opening Stock Qty *',
                                      hintText: 'e.g. 10',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: unitCostCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(decimal: true),
                                    onChanged: (_) {
                                      setModalState(() {
                                        final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                                        final c = double.tryParse(unitCostCtrl.text.trim()) ?? 0;
                                        final d = double.tryParse(discountCtrl.text.trim()) ?? 0;
                                        syncSplitDefaults((q * c - d).clamp(0.0, 9999999.0));
                                      });
                                    },
                                    decoration: const InputDecoration(
                                      labelText: 'Buy Cost / Unit (BHD) *',
                                      hintText: '0.000',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: sellPriceCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(decimal: true),
                                    decoration: const InputDecoration(
                                      labelText: 'Selling Price (BHD) *',
                                      hintText: '0.000',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: thresholdCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Low Stock Alert Level',
                                      hintText: 'e.g. 5',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ] else ...[
                            if (store.products.isEmpty)
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: AppColors.warningLight,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'No products exist yet. Switch to "New Product & Initial Stock" above to add your first item.',
                                ),
                              )
                            else ...[
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: DropdownButtonFormField<ProductModel>(
                                      initialValue: selectedProduct,
                                      isExpanded: true,
                                      decoration:
                                          const InputDecoration(labelText: 'Select Product *'),
                                      items: store.products
                                          .map(
                                            (p) => DropdownMenuItem(
                                              value: p,
                                              child: Text(
                                                '${p.sku} — ${p.name} (${p.stockQuantity} ${p.unit})',
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (val) {
                                        if (val == null) return;
                                        setModalState(() {
                                          selectedProduct = val;
                                          unitCostCtrl.text = val.purchaseCost.toStringAsFixed(3);
                                          newCountCtrl.text = val.stockQuantity.toString();
                                          remindAtDate = val.remindAt;
                                          final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                                          final d = double.tryParse(discountCtrl.text.trim()) ?? 0;
                                          syncSplitDefaults((q * val.purchaseCost - d).clamp(0.0, 9999999.0));
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    flex: 2,
                                    child: DropdownButtonFormField<String>(
                                      initialValue: existingActionType,
                                      isExpanded: true,
                                      decoration: const InputDecoration(labelText: 'Action *'),
                                      items: const [
                                        DropdownMenuItem(
                                          value: 'PURCHASE_RECEIPT',
                                          child: Text('Purchase In (+)'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'MANUAL_ADJUSTMENT',
                                          child: Text('Count Adjustment'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'DAMAGE_LOSS',
                                          child: Text('Damage / Waste (-)'),
                                        ),
                                      ],
                                      onChanged: (val) {
                                        if (val == null) return;
                                        setModalState(() => existingActionType = val);
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              if (existingActionType == 'PURCHASE_RECEIPT')
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: qtyCtrl,
                                        keyboardType: TextInputType.number,
                                        onChanged: (_) => setModalState(() {
                                          final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                                          final c = double.tryParse(unitCostCtrl.text.trim()) ?? 0;
                                          final d = double.tryParse(discountCtrl.text.trim()) ?? 0;
                                          syncSplitDefaults((q * c - d).clamp(0.0, 9999999.0));
                                        }),
                                        decoration: const InputDecoration(
                                          labelText: 'Quantity Bought (+) *',
                                          hintText: 'e.g. 10',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextField(
                                        controller: unitCostCtrl,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(decimal: true),
                                        onChanged: (_) => setModalState(() {
                                          final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                                          final c = double.tryParse(unitCostCtrl.text.trim()) ?? 0;
                                          final d = double.tryParse(discountCtrl.text.trim()) ?? 0;
                                          syncSplitDefaults((q * c - d).clamp(0.0, 9999999.0));
                                        }),
                                        decoration: const InputDecoration(
                                          labelText: 'Buy Price / Unit (BHD) *',
                                          hintText: '0.000',
                                          helperText: 'Recalculates Weighted Avg Cost (AVCO)',
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              else
                                TextField(
                                  controller: newCountCtrl,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setModalState(() {}),
                                  decoration: InputDecoration(
                                    labelText: existingActionType == 'DAMAGE_LOSS'
                                        ? 'New Remaining Stock Count *'
                                        : 'New Verified Stock Count *',
                                    helperText:
                                        'Current system stock: ${selectedProduct?.stockQuantity ?? 0} ${selectedProduct?.unit ?? 'pcs'}. Ledger adjusts COGS (5010) vs Inventory (1300).',
                                  ),
                                ),
                            ],
                          ],

                          const SizedBox(height: 14),

                          // 3. Optional Date to Remind + Reference #
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: remindAtDate ??
                                          DateTime.now().add(const Duration(days: 7)),
                                      firstDate: DateTime(2024),
                                      lastDate: DateTime(2035),
                                    );
                                    if (picked != null) {
                                      setModalState(() => remindAtDate = picked);
                                    }
                                  },
                                  child: InputDecorator(
                                    decoration: InputDecoration(
                                      labelText: 'Date to Remind (Optional Reorder Alert)',
                                      prefixIcon: const Icon(Icons.event_available_outlined, size: 18),
                                      suffixIcon: remindAtDate != null
                                          ? IconButton(
                                              icon: const Icon(Icons.clear, size: 16),
                                              onPressed: () =>
                                                  setModalState(() => remindAtDate = null),
                                            )
                                          : null,
                                    ),
                                    child: Text(
                                      remindAtDate != null
                                          ? DateFormat('dd MMM yyyy').format(remindAtDate!)
                                          : 'No reminder set (click to pick date)',
                                      style: remindAtDate != null
                                          ? AppTypography.bodyMedium
                                          : AppTypography.metadata,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: referenceCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Supplier Invoice / Reference #',
                                    hintText: 'e.g. BILL-2026-041',
                                    helperText: 'Links log to paper bill or PO number',
                                  ),
                                ),
                              ),
                            ],
                          ),

                          // 4. Payment Source & Accounting Impact (Cash / Bank / Split / Credit)
                          if (showPaymentBox) ...[
                            const SizedBox(height: 18),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppColors.primaryAccentLight.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: AppColors.primaryAccent.withValues(alpha: 0.25),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Accounting Payment Source',
                                        style: AppTypography.bodyMedium.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        'Total Purchase: ${CurrencyFormatter.formatBHD(totalCost)}',
                                        style: AppTypography.bodyMedium.copyWith(
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.primaryAccent,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: DropdownButtonFormField<String>(
                                          value: paymentMethod,
                                          isExpanded: true,
                                          decoration: const InputDecoration(
                                            labelText: 'Payment Source',
                                            fillColor: Colors.white,
                                            filled: true,
                                          ),
                                          items: const [
                                            DropdownMenuItem(value: 'CASH', child: Text('Cash')),
                                            DropdownMenuItem(value: 'BANK', child: Text('Bank')),
                                            DropdownMenuItem(value: 'SPLIT', child: Text('Split (Cash & Bank)')),
                                            DropdownMenuItem(value: 'CREDIT', child: Text('Supplier Credit')),
                                          ],
                                          onChanged: (val) {
                                            if (val != null) {
                                              setModalState(() {
                                                paymentMethod = val;
                                                syncSplitDefaults(totalCost);
                                              });
                                            }
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        flex: 2,
                                        child: TextField(
                                          controller: discountCtrl,
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          onChanged: (_) => setModalState(() {
                                            final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                                            final c = double.tryParse(unitCostCtrl.text.trim()) ?? 0;
                                            final d = double.tryParse(discountCtrl.text.trim()) ?? 0;
                                            syncSplitDefaults((q * c - d).clamp(0.0, 9999999.0));
                                          }),
                                          decoration: InputDecoration(
                                            labelText: 'Supplier Discount (BHD)',
                                            hintText: '0.000',
                                            errorText: discountError,
                                            errorMaxLines: 2,
                                            fillColor: Colors.white,
                                            filled: true,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (paymentMethod == 'SPLIT') ...[
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: cashSplitCtrl,
                                            keyboardType: const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                            onChanged: (_) => setModalState(() {}),
                                            decoration: const InputDecoration(
                                              labelText: 'Cash Paid (BHD)',
                                              fillColor: Colors.white,
                                              filled: true,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: TextField(
                                            controller: bankSplitCtrl,
                                            keyboardType: const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                            onChanged: (_) => setModalState(() {}),
                                            decoration: const InputDecoration(
                                              labelText: 'Bank Paid (BHD)',
                                              fillColor: Colors.white,
                                              filled: true,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (splitError != null) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        splitError,
                                        style: AppTypography.metadata.copyWith(
                                          color: AppColors.danger,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                    'Posts Journal Entry automatically: Debit Merchandise Inventory ${CurrencyFormatter.formatBHD(totalCost)}, Credit ${paymentMethod == 'CASH' ? 'Cash on Hand' : paymentMethod == 'BANK' ? 'Bank Account' : paymentMethod == 'CREDIT' ? 'Supplier Accounts Payable' : 'Cash and Bank'}.',
                                    style: AppTypography.metadata,
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // 5. Supplier Details Section (Existing or Inline Create)
                          if (isNewProductMode || existingActionType == 'PURCHASE_RECEIPT') ...[
                            const SizedBox(height: 18),
                            Text(
                              'Supplier / Vendor Details',
                              style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              initialValue: supplierSelection,
                              decoration: const InputDecoration(labelText: 'Supplier Option'),
                              items: [
                                const DropdownMenuItem(
                                  value: '__NONE__',
                                  child: Text('No supplier specified'),
                                ),
                                const DropdownMenuItem(
                                  value: '__NEW__',
                                  child: Text('Enter & Save New Supplier Details'),
                                ),
                                ...store.suppliers.map(
                                  (s) => DropdownMenuItem(
                                    value: s.id,
                                    child: Text(
                                      s.phone != null && s.phone!.isNotEmpty
                                          ? '${s.name} (${s.phone})'
                                          : s.name,
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: (val) {
                                if (val != null) setModalState(() => supplierSelection = val);
                              },
                            ),
                            if (supplierSelection == '__NEW__') ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: supCompanyCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Supplier Company Name',
                                        hintText: 'e.g. Delmon Foods W.L.L.',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextField(
                                      controller: supContactCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Contact Person',
                                        hintText: 'e.g. Jasim Al-Mansoor',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: supPhoneCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Phone Number',
                                        hintText: '+973 17820011',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextField(
                                      controller: supEmailCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Supplier Email',
                                        hintText: 'orders@supplier.bh',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],

                          // 6. Real OS File Explorer Receipt Attachment & Optional Note
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              OutlinedButton.icon(
                                onPressed: () async {
                                  try {
                                    final res = await PlatformHelper.pickAttachmentFile();
                                    if (res != null) {
                                      setModalState(() => pickedFile = res);
                                    }
                                  } catch (e) {
                                    _showFeedback(false, e.toString().replaceFirst('FormatException: ', ''));
                                  }
                                },
                                icon: Icon(
                                  pickedFile != null
                                      ? Icons.check_circle_outline
                                      : Icons.upload_file_outlined,
                                  size: 16,
                                  color: pickedFile != null ? AppColors.success : null,
                                ),
                                label: Text(
                                  pickedFile != null
                                      ? 'Attached: ${pickedFile!.fileName} (${(pickedFile!.byteLength / 1024).toStringAsFixed(0)} KB)'
                                      : 'Attach Invoice / Bill Photo (File Explorer)',
                                ),
                              ),
                              if (pickedFile != null) ...[
                                const SizedBox(width: 8),
                                IconButton(
                                  tooltip: 'Remove attachment',
                                  onPressed: () => setModalState(() => pickedFile = null),
                                  icon: const Icon(Icons.close, size: 18, color: AppColors.danger),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: noteCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Notes (Optional)',
                              hintText: 'Delivery batch notes or adjustment explanation',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const Divider(height: 1, color: AppColors.borderSubtle),
                  // Footer Actions
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton.icon(
                          icon: isSubmitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.save_outlined, size: 18),
                          label: Text(
                            isSubmitting
                                ? 'Posting...'
                                : (isNewProductMode
                                    ? 'Create Product & Post Ledger'
                                    : 'Save Stock Movement'),
                          ),
                          onPressed: !canSubmit
                              ? null
                              : () async {
                                  setModalState(() => isSubmitting = true);

                                  Map<String, dynamic>? inlineSupplier;
                                  String? supplierId;
                                  if (supplierSelection == '__NEW__' &&
                                      supCompanyCtrl.text.trim().length >= 2) {
                                    inlineSupplier = {
                                      'name': supCompanyCtrl.text.trim(),
                                      if (supContactCtrl.text.trim().isNotEmpty)
                                        'contactPerson': supContactCtrl.text.trim(),
                                      if (supPhoneCtrl.text.trim().isNotEmpty)
                                        'phone': supPhoneCtrl.text.trim(),
                                      if (supEmailCtrl.text.trim().isNotEmpty)
                                        'email': supEmailCtrl.text.trim(),
                                    };
                                  } else if (supplierSelection != '__NONE__' &&
                                      supplierSelection != '__NEW__') {
                                    supplierId = supplierSelection;
                                  }

                                  final payload = isNewProductMode
                                      ? <String, dynamic>{
                                          'mode': 'NEW_PRODUCT',
                                          'name': nameCtrl.text.trim(),
                                          if (descriptionCtrl.text.trim().isNotEmpty)
                                            'description': descriptionCtrl.text.trim(),
                                          'sku': normalizedSku,
                                          if (selectedCategoryId != null)
                                            'categoryId': selectedCategoryId,
                                          'unit': unitCtrl.text.trim().isEmpty
                                              ? 'pcs'
                                              : unitCtrl.text.trim(),
                                          'purchaseCost': costVal,
                                          'sellingPrice':
                                              double.tryParse(sellPriceCtrl.text.trim()) ?? 0.0,
                                          'initialStock': qtyVal,
                                          'reorderThreshold':
                                              double.tryParse(thresholdCtrl.text.trim()) ?? 5,
                                          if (remindAtDate != null)
                                            'remindAt':
                                                DateFormat('yyyy-MM-dd').format(remindAtDate!),
                                          if (supplierId != null) 'supplierId': supplierId,
                                          if (inlineSupplier != null)
                                            'inlineSupplier': inlineSupplier,
                                          'paymentMethod': paymentMethod,
                                          if (discountVal > 0) 'discountAmount': discountVal,
                                          if (paymentMethod == 'SPLIT') ...{
                                            'cashAmount':
                                                double.tryParse(cashSplitCtrl.text.trim()) ?? 0.0,
                                            'bankAmount':
                                                double.tryParse(bankSplitCtrl.text.trim()) ?? 0.0,
                                          },
                                          if (referenceCtrl.text.trim().isNotEmpty)
                                            'referenceId': referenceCtrl.text.trim(),
                                          if (pickedFile != null) ...{
                                            'receiptFileName': pickedFile!.fileName,
                                            'receiptFileData': pickedFile!.dataUri,
                                          },
                                          if (noteCtrl.text.trim().isNotEmpty)
                                            'note': noteCtrl.text.trim(),
                                        }
                                      : <String, dynamic>{
                                          'mode': 'EXISTING_PRODUCT',
                                          'productId': selectedProduct!.id,
                                          'movementType': existingActionType,
                                          if (existingActionType == 'PURCHASE_RECEIPT') ...{
                                            'quantity': qtyVal,
                                            'unitCost': costVal,
                                            'paymentMethod': paymentMethod,
                                            if (discountVal > 0) 'discountAmount': discountVal,
                                            if (paymentMethod == 'SPLIT') ...{
                                              'cashAmount':
                                                  double.tryParse(cashSplitCtrl.text.trim()) ?? 0.0,
                                              'bankAmount':
                                                  double.tryParse(bankSplitCtrl.text.trim()) ?? 0.0,
                                            },
                                          } else ...{
                                            'newQuantity':
                                                double.tryParse(newCountCtrl.text.trim()) ?? 0.0,
                                          },
                                          if (remindAtDate != null)
                                            'remindAt':
                                                DateFormat('yyyy-MM-dd').format(remindAtDate!),
                                          if (supplierId != null) 'supplierId': supplierId,
                                          if (inlineSupplier != null)
                                            'inlineSupplier': inlineSupplier,
                                          if (referenceCtrl.text.trim().isNotEmpty)
                                            'referenceId': referenceCtrl.text.trim(),
                                          if (pickedFile != null) ...{
                                            'receiptFileName': pickedFile!.fileName,
                                            'receiptFileData': pickedFile!.dataUri,
                                          },
                                          if (noteCtrl.text.trim().isNotEmpty)
                                            'note': noteCtrl.text.trim(),
                                        };

                                  final res = await store.logUnifiedStockMovement(payload);
                                  if (!ctx.mounted) return;
                                  if (res.success) {
                                    Navigator.pop(ctx);
                                    _showFeedback(true, res.message);
                                  } else {
                                    setModalState(() => isSubmitting = false);
                                    _showFeedback(false, res.message);
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // =========================================================================
  // 3. EDIT PRODUCT MODAL (Catalog)
  // =========================================================================

  void _openEditProductModal(ProductModel p) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final nameCtrl = TextEditingController(text: p.name);
    final descriptionCtrl = TextEditingController(text: p.description ?? '');
    final priceCtrl = TextEditingController(text: p.sellingPrice.toStringAsFixed(3));
    final thresholdCtrl = TextEditingController(text: p.reorderThreshold.toString());
    final unitCtrl = TextEditingController(text: p.unit);
    String? selectedCategoryId = p.categoryId;
    DateTime? remindAtDate = p.remindAt;
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Edit Product: ${p.sku}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Product Name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descriptionCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Technical Specifications / Details',
                    hintText: 'e.g. AMD Ryzen 5 7535HS | 16GB DDR5 | 512GB NVMe SSD | RTX 2050 4GB | 15.6" FHD 144Hz',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: store.productCategories.any((c) => c.id == selectedCategoryId)
                      ? selectedCategoryId
                      : null,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Uncategorized')),
                    ...store.productCategories.map(
                      (c) => DropdownMenuItem<String?>(value: c.id, child: Text(c.name)),
                    ),
                  ],
                  onChanged: (val) => setModalState(() => selectedCategoryId = val),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Selling Price (BHD)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: thresholdCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Low Stock Threshold'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 90,
                      child: TextField(
                        controller: unitCtrl,
                        decoration: const InputDecoration(labelText: 'Unit'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: remindAtDate ?? DateTime.now().add(const Duration(days: 7)),
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) {
                      setModalState(() => remindAtDate = picked);
                    }
                  },
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: 'Date to Remind (Optional Buy Alert)',
                      prefixIcon: const Icon(Icons.event_available_outlined, size: 18),
                      suffixIcon: remindAtDate != null
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () => setModalState(() => remindAtDate = null),
                            )
                          : null,
                    ),
                    child: Text(
                      remindAtDate != null
                          ? DateFormat('dd MMM yyyy').format(remindAtDate!)
                          : 'No reminder date set',
                      style: remindAtDate != null ? AppTypography.bodyMedium : AppTypography.metadata,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      setModalState(() => isSaving = true);
                      final res = await store.updateProduct(p.id, {
                        'name': nameCtrl.text.trim(),
                        'description': descriptionCtrl.text.trim().isEmpty
                            ? null
                            : descriptionCtrl.text.trim(),
                        'categoryId': selectedCategoryId,
                        'sellingPrice': double.tryParse(priceCtrl.text) ?? p.sellingPrice,
                        'reorderThreshold':
                            int.tryParse(thresholdCtrl.text) ?? p.reorderThreshold,
                        'unit': unitCtrl.text.trim(),
                        'remindAt':
                            remindAtDate != null ? DateFormat('yyyy-MM-dd').format(remindAtDate!) : null,
                      });
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      _showFeedback(res.success, res.message);
                    },
              child: Text(isSaving ? 'Saving...' : 'Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteProduct(ProductModel p) {
    final store = ApexScope.of(context).apexStore;
    bool isArchiving = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Archive Product: ${p.sku}'),
          content: Text(
            'Archive "${p.name}"? It will be hidden from POS and new Invoices, while historical ledger entries and invoices remain preserved in PostgreSQL.',
          ),
          actions: [
            OutlinedButton(
              onPressed: isArchiving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: isArchiving
                  ? null
                  : () async {
                      setDialogState(() => isArchiving = true);
                      final res = await store.updateProduct(p.id, {'isActive': false});
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      _showFeedback(res.success, res.success ? '${p.name} moved to Recycle Bin.' : res.message);
                    },
              child: isArchiving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Archive Product'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openArchivedProductsDialog() async {
    final store = ApexScope.of(context).apexStore;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ArchivedProductsDialog(
        store: store,
        onFeedback: _showFeedback,
      ),
    );
  }

  // =========================================================================
  // 4. EDIT & DELETE STOCK MOVEMENT MODALS (With Ledger Sync / Reversal)
  // =========================================================================

  void _openEditStockMovementModal(StockMovementModel mov) {
    final store = ApexScope.of(context).apexStore;
    final qtyCtrl = TextEditingController(text: mov.quantity.toString());
    final costCtrl = TextEditingController(text: mov.costPerUnit.toStringAsFixed(3));
    final refCtrl = TextEditingController(text: mov.reference == '—' ? '' : mov.reference);
    final noteCtrl = TextEditingController(text: mov.note ?? '');
    final reasonCtrl = TextEditingController(text: 'Corrected stock movement details');
    String paymentMethod = mov.paymentMethod;
    final cashCtrl = TextEditingController(text: mov.cashAmount.toStringAsFixed(3));
    final bankCtrl = TextEditingController(text: mov.bankAmount.toStringAsFixed(3));
    String? supplierId = mov.supplierId;
    bool isSaving = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final qty = double.tryParse(qtyCtrl.text.trim()) ?? 0;
          final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
          final total = (qty.abs() * cost);

          String? splitError;
          if (mov.type == 'PURCHASE_RECEIPT' && paymentMethod == 'SPLIT') {
            final c = double.tryParse(cashCtrl.text.trim()) ?? -1;
            final b = double.tryParse(bankCtrl.text.trim()) ?? -1;
            if (c < 0 || b < 0 || (c + b - total).abs() > 0.002) {
              splitError =
                  'Cash + Bank must equal total BHD ${total.toStringAsFixed(3)}';
            }
          }

          return AlertDialog(
            title: Text('Edit Stock Log: ${mov.productName}'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Updates product stock, recalculates ledger debit/credit lines${mov.journalEntryNumber != null ? " (${mov.journalEntryNumber})" : ""}, and writes an audit revision.',
                      style: AppTypography.metadata,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setModalState(() {}),
                            decoration: const InputDecoration(labelText: 'Quantity'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: costCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setModalState(() {}),
                            decoration: const InputDecoration(labelText: 'Cost / Unit (BHD)'),
                          ),
                        ),
                      ],
                    ),
                    if (mov.type == 'PURCHASE_RECEIPT') ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String?>(
                        initialValue: supplierId,
                        decoration: const InputDecoration(labelText: 'Supplier'),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('None')),
                          ...store.suppliers.map(
                            (s) => DropdownMenuItem<String?>(value: s.id, child: Text(s.name)),
                          ),
                        ],
                        onChanged: (val) => setModalState(() => supplierId = val),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final opt in const [
                            ('CASH', 'Cash (1010)'),
                            ('BANK', 'Bank (1020)'),
                            ('SPLIT', 'Split'),
                            ('CREDIT', 'Credit / AP (2010)'),
                          ])
                            ChoiceChip(
                              label: Text(opt.$2),
                              selected: paymentMethod == opt.$1,
                              onSelected: (_) {
                                setModalState(() {
                                  paymentMethod = opt.$1;
                                  if (opt.$1 == 'SPLIT') {
                                    cashCtrl.text = (total / 2).toStringAsFixed(3);
                                    bankCtrl.text =
                                        (total - double.parse(cashCtrl.text)).toStringAsFixed(3);
                                  }
                                });
                              },
                            ),
                        ],
                      ),
                      if (paymentMethod == 'SPLIT') ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: cashCtrl,
                                onChanged: (_) => setModalState(() {}),
                                decoration: const InputDecoration(labelText: 'Cash Amount (BHD)'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: bankCtrl,
                                onChanged: (_) => setModalState(() {}),
                                decoration: const InputDecoration(labelText: 'Bank Amount (BHD)'),
                              ),
                            ),
                          ],
                        ),
                        if (splitError != null) ...[
                          const SizedBox(height: 6),
                          Text(splitError, style: TextStyle(color: AppColors.danger, fontSize: 12)),
                        ],
                      ],
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: refCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Supplier Bill / Reference #',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(labelText: 'Note'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: reasonCtrl,
                      decoration: const InputDecoration(labelText: 'Audit Edit Reason *'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: (isSaving || splitError != null)
                    ? null
                    : () async {
                        setModalState(() => isSaving = true);
                        final res = await store.editStockMovement(mov.id, {
                          'quantity': qty,
                          'costPerUnit': cost,
                          'paymentMethod': paymentMethod,
                          if (paymentMethod == 'SPLIT') ...{
                            'cashAmount': double.tryParse(cashCtrl.text.trim()) ?? 0.0,
                            'bankAmount': double.tryParse(bankCtrl.text.trim()) ?? 0.0,
                          },
                          'supplierId': supplierId,
                          'referenceId': refCtrl.text.trim().isEmpty ? null : refCtrl.text.trim(),
                          'note': noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                          'reasonNote': reasonCtrl.text.trim().isEmpty
                              ? 'Stock movement edited'
                              : reasonCtrl.text.trim(),
                        });
                        if (!ctx.mounted) return;
                        if (res.success) {
                          Navigator.pop(ctx);
                          _showFeedback(true, res.message);
                        } else {
                          setModalState(() => isSaving = false);
                          _showFeedback(false, res.message);
                        }
                      },
                child: Text(isSaving ? 'Updating...' : 'Update & Sync Ledger'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _confirmDeleteStockMovement(StockMovementModel mov) {
    final store = ApexScope.of(context).apexStore;
    bool isDeleting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Delete Stock Movement & Reverse Ledger'),
          content: SizedBox(
            width: 420,
            child: Text(
              'Delete "${mov.productName}" (${mov.quantity >= 0 ? '+${mov.quantity}' : '${mov.quantity}'})? '
              'Product inventory will be restored immediately and linked accounting entry '
              '${mov.journalEntryNumber ?? ''} will receive an automatic compensating reversal.',
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: isDeleting ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: isDeleting
                  ? null
                  : () async {
                      setModalState(() => isDeleting = true);
                      final res = await store.deleteStockMovement(mov.id);
                      if (!ctx.mounted) return;
                      if (res.success || res.message.contains('already deleted')) {
                        Navigator.pop(ctx);
                        _showFeedback(res.success, res.message);
                      } else {
                        setModalState(() => isDeleting = false);
                        _showFeedback(false, res.message);
                      }
                    },
              child: Text(isDeleting ? 'Reversing...' : 'Delete & Reverse'),
            ),
          ],
        ),
      ),
    );
  }

  void _openVendorDetailsModal(StockMovementModel mov) {
    final store = ApexScope.of(context).apexStore;
    final supplier = store.suppliers
        .where((s) => s.id == mov.supplierId || s.name == mov.supplierCompanyName)
        .firstOrNull;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.store_outlined, color: AppColors.primaryAccent),
            const SizedBox(width: 8),
            Expanded(child: Text(mov.supplierCompanyName, overflow: TextOverflow.ellipsis)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _kvRow('Contact Person', mov.supplierContactPerson),
              const SizedBox(height: 8),
              _kvRow('Phone Number', mov.supplierPhone),
              const SizedBox(height: 8),
              _kvRow('Email Address', mov.supplierEmail),
              const SizedBox(height: 8),
              _kvRow('Bill Reference #', mov.reference),
              if (mov.journalEntryNumber != null) ...[
                const SizedBox(height: 8),
                _kvRow('Ledger Journal #', mov.journalEntryNumber!),
              ],
            ],
          ),
        ),
        actions: [
          if (supplier != null || mov.supplierId != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Edit Supplier Details'),
              onPressed: () {
                Navigator.pop(ctx);
                _openEditSupplierModal(mov, supplier);
              },
            ),
          ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  void _openEditSupplierModal(StockMovementModel mov, SupplierModel? supplier) {
    final store = ApexScope.of(context).apexStore;
    final supId = supplier?.id ?? mov.supplierId;
    if (supId == null) return;

    final nameCtrl = TextEditingController(text: supplier?.name ?? mov.supplierCompanyName);
    final contactCtrl = TextEditingController(text: supplier?.contactPerson ?? mov.supplierContactPerson);
    final phoneCtrl = TextEditingController(text: supplier?.phone ?? mov.supplierPhone);
    final emailCtrl = TextEditingController(text: supplier?.email ?? mov.supplierEmail);
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Edit Supplier Details'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Company Name *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: contactCtrl,
                  decoration: const InputDecoration(labelText: 'Contact Person'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  decoration: const InputDecoration(labelText: 'Phone Number'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: emailCtrl,
                  decoration: const InputDecoration(labelText: 'Email Address'),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      if (name.length < 2) {
                        _showFeedback(false, 'Supplier company name must be at least 2 characters.');
                        return;
                      }
                      setModalState(() => isSaving = true);
                      final res = await store.updateSupplier(supId, {
                        'name': name,
                        'contactPerson': contactCtrl.text.trim(),
                        'phone': phoneCtrl.text.trim(),
                        'email': emailCtrl.text.trim(),
                      });
                      if (!ctx.mounted) return;
                      if (res.success) {
                        setState(() {
                          mov.supplierCompanyName = name;
                          mov.supplierName = name;
                          mov.supplierContactPerson = contactCtrl.text.trim();
                          mov.supplierPhone = phoneCtrl.text.trim();
                          mov.supplierEmail = emailCtrl.text.trim();
                        });
                        Navigator.pop(ctx);
                        _showFeedback(true, res.message);
                      } else {
                        setModalState(() => isSaving = false);
                        _showFeedback(false, res.message);
                      }
                    },
              child: Text(isSaving ? 'Saving...' : 'Update Supplier'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openReceiptPreview(StockMovementModel mov) async {
    final store = ApexScope.of(context).apexStore;
    if (!mov.hasReceipt) {
      _showFeedback(false, 'No invoice or bill photo attached to this log.');
      return;
    }

    try {
      final rec = await store.getStockMovementReceipt(mov.id);
      if (!mounted) return;
      final fileName = rec.fileName ?? mov.receiptPhotoName ?? 'receipt';
      final rawData = rec.fileData ?? '';

      Uint8List? bytes;
      String mime = '';
      if (rawData.startsWith('data:')) {
        final commaIdx = rawData.indexOf(',');
        if (commaIdx > 5) {
          mime = rawData.substring(5, commaIdx).split(';').first.toLowerCase();
          bytes = base64Decode(rawData.substring(commaIdx + 1));
        }
      } else if (rawData.isNotEmpty) {
        bytes = base64Decode(rawData);
      }

      final isImage = bytes != null &&
          (mime.startsWith('image/') ||
              fileName.toLowerCase().endsWith('.png') ||
              fileName.toLowerCase().endsWith('.jpg') ||
              fileName.toLowerCase().endsWith('.jpeg') ||
              fileName.toLowerCase().endsWith('.webp'));

      showDialog(
        context: context,
        builder: (ctx) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: Container(
            width: 520,
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.receipt_long_outlined, color: AppColors.primaryAccent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        fileName,
                        style: AppTypography.sectionHeading,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (isImage)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 380),
                      child: Center(child: Image.memory(bytes!, fit: BoxFit.contain)),
                    ),
                  )
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: AppColors.primaryBackground,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      children: [
                        const Icon(Icons.picture_as_pdf_outlined, size: 48, color: AppColors.primaryAccent),
                        const SizedBox(height: 10),
                        Text(fileName, style: AppTypography.bodyMedium),
                        if (bytes != null)
                          Text(
                            '${(bytes.length / 1024).toStringAsFixed(1)} KB',
                            style: AppTypography.metadata,
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (bytes != null)
                      OutlinedButton.icon(
                        onPressed: () async {
                          final savedPath =
                              await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes!);
                          if (!mounted) return;
                          _showFeedback(true, 'Opened $savedPath');
                        },
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Open in Default Viewer'),
                      ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      _showFeedback(false, e.toString());
    }
  }

  Widget _kvRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: AppTypography.metadata),
        Text(value, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
      ],
    );
  }

  // =========================================================================
  // MAIN SCREEN BUILD
  // =========================================================================

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    return ListenableBuilder(
      listenable: Listenable.merge([store, dataRefreshNotifier]),
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final auth = scope.authService;
    final company = auth.currentCompany;
    final skuPrefix = company?.skuPrefix ?? 'PR';

    final categoryOptions = <String>[
      'All',
      ...store.productCategories.map((c) => c.name),
      if (store.products.any((p) => p.category == 'Uncategorized')) 'Uncategorized',
    ];
    if (!categoryOptions.contains(_selectedCategoryFilter)) {
      _selectedCategoryFilter = 'All';
    }

    final filteredProducts = store.products.where((p) {
      if (!p.isActive) return false;
      if (_lowStockOnly && !p.isLowStock) return false;
      if (_selectedCategoryFilter != 'All' && p.category != _selectedCategoryFilter) return false;
      if (!matchesDateRange(p.createdAt, _dateRange)) return false;
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        return p.name.toLowerCase().contains(q) ||
            p.sku.toLowerCase().contains(q) ||
            p.barcode.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    final lowStockCount = store.products.where((p) => p.isLowStock).length;
    final dueRemindersCount = store.products.where((p) => p.isReminderDue).length;
    final totalStockValuation = store.products.fold(0.0, (sum, p) => sum + p.totalValuation);
    final movements = store.stockMovements.where((m) {
      if (!matchesDateRange(m.date, _dateRange)) return false;
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        return m.productName.toLowerCase().contains(q) ||
            m.productSku.toLowerCase().contains(q) ||
            m.reference.toLowerCase().contains(q) ||
            m.supplierName.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    final totalProducts = filteredProducts.length;
    final maxCatalogPage = math.max(1, (totalProducts / _catalogPageSize).ceil());
    final effectiveCatalogPage = _catalogPage.clamp(1, maxCatalogPage);
    final catalogStart = (effectiveCatalogPage - 1) * _catalogPageSize;
    final pagedProducts = totalProducts == 0
        ? <ProductModel>[]
        : filteredProducts.skip(catalogStart).take(_catalogPageSize).toList();

    final totalMovements = movements.length;
    final maxMovementPage = math.max(1, (totalMovements / _movementPageSize).ceil());
    final effectiveMovementPage = _movementPage.clamp(1, maxMovementPage);
    final movementStart = (effectiveMovementPage - 1) * _movementPageSize;
    final pagedMovements = totalMovements == 0
        ? <StockMovementModel>[]
        : movements.skip(movementStart).take(_movementPageSize).toList();

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header with Single Unified Log Stock Movement button + New Category + SKU Format
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Inventory & Valuation Engine', style: AppTypography.pageHeading),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${store.products.length} products | Valuation: ${CurrencyFormatter.formatBHD(totalStockValuation)} | $lowStockCount low stock',
                        style: AppTypography.metadata,
                      ),
                      if (dueRemindersCount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primaryAccentLight,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$dueRemindersCount due buy reminder(s)',
                            style: AppTypography.metadata.copyWith(
                              color: AppColors.primaryAccent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => Month1OnboardingDialog.open(context, initialTab: 2),
                    icon: const Icon(Icons.upload_file_outlined, size: 17),
                    label: const Text('Import Stock'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openArchivedProductsDialog,
                    icon: const Icon(Icons.restore_from_trash_outlined, size: 17),
                    label: const Text('Recycle Bin'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openSkuFormatDialog,
                    icon: const Icon(Icons.qr_code_2_outlined, size: 17),
                    label: Text('SKU: $skuPrefix-XXX'),
                  ),
                  if (auth.hasPermission('inventory.create'))
                    OutlinedButton.icon(
                      onPressed: () => _openCreateCategoryDialog(),
                      icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                      label: const Text('New Category'),
                    ),
                  if (auth.hasAnyPermission(['inventory.create', 'inventory.adjust']))
                    ElevatedButton.icon(
                      onPressed: () => _openUnifiedStockLogModal(),
                      icon: const Icon(Icons.add_shopping_cart_outlined, size: 18),
                      label: const Text('Log Stock Movement'),
                    ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Tabs
          Container(
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
            ),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: AppColors.primaryAccent,
              unselectedLabelColor: AppColors.secondaryText,
              indicatorColor: AppColors.primaryAccent,
              tabs: [
                Tab(text: 'Product Catalog (${filteredProducts.length})'),
                Tab(text: 'Stock Movement History (${movements.length})'),
              ],
            ),
          ),

          const SizedBox(height: 16),
          if (store.isLoadingInventory && store.products.isEmpty) ...[
            const LinearProgressIndicator(minHeight: 3),
            const SizedBox(height: 10),
          ],

          // Tab Views
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // TAB 1: PRODUCT CATALOG
                AppCard(
                  padding: EdgeInsets.zero,
                  expandChild: true,
                  child: Column(
                    children: [
                      // Filter & Search Bar
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: TextField(
                                onChanged: (val) => setState(() { _searchQuery = val; _catalogPage = 1; }),
                                decoration: const InputDecoration(
                                  hintText: 'Search SKU, product name, or barcode...',
                                  prefixIcon: Icon(Icons.search, size: 18),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            DateRangeFilterButton(
                              selectedRange: _dateRange,
                              onChanged: (range) => setState(() {
                                _dateRange = range;
                                _catalogPage = 1;
                                _movementPage = 1;
                              }),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 190,
                              child: DropdownButtonFormField<String>(
                                initialValue: _selectedCategoryFilter,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                items: categoryOptions
                                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null) setState(() { _selectedCategoryFilter = val; _catalogPage = 1; });
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            FilterChip(
                              label: Text('Low Stock ($lowStockCount)'),
                              selected: _lowStockOnly,
                              onSelected: (val) => setState(() { _lowStockOnly = val; _catalogPage = 1; }),
                              selectedColor: AppColors.warningLight,
                              checkmarkColor: AppColors.warning,
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.borderSubtle),

                      // Catalog Table
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: math.max(1080.0, constraints.maxWidth),
                              ),
                              child: SingleChildScrollView(
                                child: Table(
                                  columnWidths: const {
                                    0: FlexColumnWidth(1.1), // SKU
                                    1: FlexColumnWidth(2.6), // Product Name
                                    2: FlexColumnWidth(2.1), // Category (wide enough for 'Uncategorized')
                                    3: FlexColumnWidth(1.0), // Stock
                                    4: FlexColumnWidth(1.0), // Unit
                                    5: FlexColumnWidth(1.3), // AVCO Cost
                                    6: FlexColumnWidth(1.3), // Selling Price
                                    7: FlexColumnWidth(1.4), // Total Value
                                    8: FlexColumnWidth(0.9), // Status Icon + Reminder
                                    9: FlexColumnWidth(1.5), // Actions
                                  },
                                  border: const TableBorder(
                                    horizontalInside: BorderSide(color: AppColors.borderSubtle, width: 1),
                                  ),
                                  children: [
                                    TableRow(
                                      decoration: const BoxDecoration(color: AppColors.tableHeaderBackground),
                                      children: [
                                        _th('SKU'),
                                        _th('Product Name'),
                                        _th('Category'),
                                        _th('Stock', alignRight: true),
                                        _th('Unit'),
                                        _th('AVCO Cost', alignRight: true),
                                        _th('Retail Price', alignRight: true),
                                        _th('Valuation', alignRight: true),
                                        _th('Status', alignCenter: true),
                                        _th('Actions', alignCenter: true),
                                      ],
                                    ),
                                    ...pagedProducts.map((p) {
                                final isLow = p.isLowStock;
                                final remindLabel = p.remindAt != null
                                    ? DateFormat('dd MMM yyyy').format(p.remindAt!)
                                    : null;
                                return TableRow(
                                  children: [
                                    _td(
                                      p.sku,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    _td(
                                      p.name,
                                      style: AppTypography.bodyMedium.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 12,
                                      ),
                                      child: Tooltip(
                                        message: p.category,
                                        child: Text(
                                          p.category,
                                          maxLines: 1,
                                          softWrap: false,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTypography.bodySecondary,
                                        ),
                                      ),
                                    ),
                                    _td(
                                      '${p.stockQuantity}',
                                      alignRight: true,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: isLow ? AppColors.danger : AppColors.primaryText,
                                      ),
                                    ),
                                    _td(p.unit, style: AppTypography.metadata),
                                    _td(
                                      CurrencyFormatter.formatBHD(p.purchaseCost),
                                      alignRight: true,
                                    ),
                                    _td(
                                      CurrencyFormatter.formatBHD(p.sellingPrice),
                                      alignRight: true,
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                    _td(
                                      CurrencyFormatter.formatBHD(p.totalValuation),
                                      alignRight: true,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryAccent,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 10,
                                        horizontal: 4,
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Tooltip(
                                            message: isLow
                                                ? 'Low Stock (${p.stockQuantity} <= ${p.reorderThreshold})'
                                                : 'In Stock',
                                            child: Container(
                                              padding: const EdgeInsets.all(5),
                                              decoration: BoxDecoration(
                                                color: isLow
                                                    ? AppColors.warningLight
                                                    : AppColors.successLight,
                                                shape: BoxShape.circle,
                                              ),
                                              child: Icon(
                                                isLow
                                                    ? Icons.warning_amber_rounded
                                                    : Icons.check_circle_outline,
                                                size: 16,
                                                color: isLow
                                                    ? AppColors.warning
                                                    : AppColors.success,
                                              ),
                                            ),
                                          ),
                                          if (remindLabel != null) ...[
                                            const SizedBox(width: 4),
                                            Tooltip(
                                              message: p.isReminderDue
                                                  ? 'Buy reminder DUE ($remindLabel)'
                                                  : 'Buy reminder scheduled: $remindLabel',
                                              child: Icon(
                                                Icons.event_available_outlined,
                                                size: 16,
                                                color: p.isReminderDue
                                                    ? AppColors.danger
                                                    : AppColors.primaryAccent,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: const Icon(Icons.add_circle_outline, size: 17),
                                            tooltip: 'Log Stock for ${p.sku}',
                                            onPressed: () =>
                                                _openUnifiedStockLogModal(preselectedProduct: p),
                                            style: IconButton.styleFrom(
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              minimumSize: const Size(28, 28),
                                              padding: EdgeInsets.zero,
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.edit_outlined, size: 17),
                                            tooltip: 'Edit Product',
                                            onPressed: () => _openEditProductModal(p),
                                            style: IconButton.styleFrom(
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              minimumSize: const Size(28, 28),
                                              padding: EdgeInsets.zero,
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              size: 17,
                                              color: AppColors.danger,
                                            ),
                                            tooltip: 'Archive Product',
                                            onPressed: () => _confirmDeleteProduct(p),
                                            style: IconButton.styleFrom(
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              minimumSize: const Size(28, 28),
                                              padding: EdgeInsets.zero,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AppTablePagination(
                  currentPage: effectiveCatalogPage,
                  totalRecords: totalProducts,
                  pageSize: _catalogPageSize,
                  onPageChanged: (p) => setState(() => _catalogPage = p),
                  onPageSizeChanged: (s) => setState(() {
                    _catalogPageSize = s;
                    _catalogPage = 1;
                  }),
                ),
              ],
            ),
          ),

                // TAB 2: STOCK MOVEMENT HISTORY (No useless Type pill; shows Cost, Payment, Journal #, Ref, Supplier, Attachment, Edit/Delete)
                AppCard(
                  padding: EdgeInsets.zero,
                  expandChild: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 260,
                                    child: TextField(
                                      onChanged: (val) => setState(() {
                                        _searchQuery = val;
                                        _movementPage = 1;
                                      }),
                                      decoration: const InputDecoration(
                                        hintText: 'Search product, SKU, ref, supplier...',
                                        prefixIcon: Icon(Icons.search, size: 17),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  DateRangeFilterButton(
                                    selectedRange: _dateRange,
                                    onChanged: (range) => setState(() {
                                      _dateRange = range;
                                      _catalogPage = 1;
                                      _movementPage = 1;
                                    }),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'Chronological stock movements synced with Double-Entry Accounting',
                              style: AppTypography.metadata,
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.borderSubtle),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: math.max(920.0, constraints.maxWidth),
                              ),
                              child: SingleChildScrollView(
                                child: Table(
                                  columnWidths: const {
                                    0: FlexColumnWidth(1.3), // Date
                                    1: FlexColumnWidth(2.2), // Product & Action
                                    2: FlexColumnWidth(1.3), // Qty & Unit Cost
                                    3: FlexColumnWidth(1.7), // Total & Payment / JE
                                    4: FlexColumnWidth(1.3), // Reference
                                    5: FlexColumnWidth(1.5), // Supplier
                                    6: FlexColumnWidth(0.9), // Receipt
                                    7: FlexColumnWidth(1.1), // Edit / Delete
                                  },
                                  border: const TableBorder(
                                    horizontalInside: BorderSide(color: AppColors.borderSubtle, width: 1),
                                  ),
                                  children: [
                                    TableRow(
                                      decoration: const BoxDecoration(color: AppColors.tableHeaderBackground),
                                      children: [
                                        _th('Date & Time'),
                                        _th('Product & Action'),
                                        _th('Qty @ Cost', alignRight: true),
                                        _th('Total & Ledger'),
                                        _th('Bill Ref #'),
                                        _th('Supplier'),
                                        _th('Bill File', alignCenter: true),
                                        _th('Actions', alignCenter: true),
                                      ],
                                    ),
                                    ...pagedMovements.map((mov) {
                                final isPos = mov.quantity > 0;
                                final payLabel = mov.paymentMethod == 'SPLIT'
                                    ? 'Split (${mov.cashAmount.toStringAsFixed(3)} + ${mov.bankAmount.toStringAsFixed(3)})'
                                    : mov.paymentMethod;
                                final actionLabel = mov.type == 'PURCHASE_RECEIPT'
                                    ? 'Purchase In'
                                    : mov.type == 'DAMAGE_LOSS'
                                        ? 'Damage Loss'
                                        : mov.type == 'POS_SALE'
                                            ? 'POS Sale'
                                            : 'Adjustment';
                                return TableRow(
                                  children: [
                                    _td(
                                      DateFormat('MMM dd, HH:mm').format(mov.date),
                                      style: AppTypography.metadata,
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            mov.productName,
                                            style: const TextStyle(fontWeight: FontWeight.w600),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            '${mov.productSku.isNotEmpty ? "${mov.productSku} • " : ""}$actionLabel',
                                            style: AppTypography.metadata,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            isPos ? '+${mov.quantity}' : '${mov.quantity}',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              color: isPos ? AppColors.success : AppColors.danger,
                                            ),
                                          ),
                                          Text(
                                            '@ ${CurrencyFormatter.formatBHD(mov.costPerUnit)}',
                                            style: AppTypography.metadata,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            CurrencyFormatter.formatBHD(mov.totalCost),
                                            style: const TextStyle(fontWeight: FontWeight.w700),
                                          ),
                                          Text(
                                            mov.journalEntryNumber != null
                                                ? '$payLabel • ${mov.journalEntryNumber}'
                                                : payLabel,
                                            style: AppTypography.metadata.copyWith(
                                              color: mov.journalEntryNumber != null
                                                  ? AppColors.primaryAccent
                                                  : AppColors.secondaryText,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    mov.reference.startsWith('BILL-')
                                        ? Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                            child: InkWell(
                                              onTap: () {
                                                store.pendingPurchaseBillNumber = mov.reference;
                                                widget.onNavigate?.call('purchases');
                                              },
                                              borderRadius: BorderRadius.circular(4),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(Icons.receipt_long_outlined, size: 13, color: AppColors.primaryAccent),
                                                  const SizedBox(width: 4),
                                                  Flexible(
                                                    child: Text(
                                                      mov.reference,
                                                      style: const TextStyle(
                                                        fontFamily: 'monospace',
                                                        fontSize: 12,
                                                        color: AppColors.primaryAccent,
                                                        fontWeight: FontWeight.w600,
                                                        decoration: TextDecoration.underline,
                                                      ),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          )
                                        : _td(
                                            mov.reference,
                                            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                                          ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 8,
                                      ),
                                      child: mov.supplierName != '—'
                                          ? InkWell(
                                              onTap: () => _openVendorDetailsModal(mov),
                                              borderRadius: BorderRadius.circular(4),
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                    Icons.store_outlined,
                                                    size: 14,
                                                    color: AppColors.primaryAccent,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Expanded(
                                                    child: Text(
                                                      mov.supplierName,
                                                      style: AppTypography.metadata.copyWith(
                                                        color: AppColors.primaryAccent,
                                                        fontWeight: FontWeight.w600,
                                                        decoration: TextDecoration.underline,
                                                      ),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            )
                                          : Text('—', style: AppTypography.metadata),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      child: Center(
                                        child: mov.hasReceipt
                                            ? IconButton(
                                                icon: const Icon(
                                                  Icons.receipt_long_outlined,
                                                  size: 18,
                                                  color: AppColors.primaryAccent,
                                                ),
                                                tooltip: 'View Bill: ${mov.receiptPhotoName}',
                                                onPressed: () => _openReceiptPreview(mov),
                                              )
                                            : Text('—', style: AppTypography.metadata),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          if (mov.type != 'POS_SALE') ...[
                                            IconButton(
                                              icon: const Icon(Icons.edit_outlined, size: 17),
                                              tooltip: 'Edit Stock Movement',
                                              onPressed: () => _openEditStockMovementModal(mov),
                                              constraints: const BoxConstraints(
                                                minWidth: 28,
                                                minHeight: 28,
                                              ),
                                              padding: EdgeInsets.zero,
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                size: 17,
                                                color: AppColors.danger,
                                              ),
                                              tooltip: 'Delete & Reverse Stock Movement',
                                              onPressed: () => _confirmDeleteStockMovement(mov),
                                              constraints: const BoxConstraints(
                                                minWidth: 28,
                                                minHeight: 28,
                                              ),
                                              padding: EdgeInsets.zero,
                                            ),
                                          ] else
                                            Text('POS', style: AppTypography.metadata),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AppTablePagination(
                  currentPage: effectiveMovementPage,
                  totalRecords: totalMovements,
                  pageSize: _movementPageSize,
                  onPageChanged: (p) => setState(() => _movementPage = p),
                  onPageSizeChanged: (s) => setState(() {
                    _movementPageSize = s;
                    _movementPage = 1;
                  }),
                ),
              ],
            ),
          ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _th(String label, {bool alignRight = false, bool alignCenter = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Text(
        label,
        textAlign: alignRight
            ? TextAlign.right
            : (alignCenter ? TextAlign.center : TextAlign.left),
        style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _td(String text, {bool alignRight = false, TextStyle? style}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      child: Text(
        text,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: style ?? AppTypography.bodyMedium,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

class _ArchivedProductsDialog extends StatefulWidget {
  final dynamic store;
  final void Function(bool success, String message) onFeedback;

  const _ArchivedProductsDialog({
    required this.store,
    required this.onFeedback,
  });

  @override
  State<_ArchivedProductsDialog> createState() => _ArchivedProductsDialogState();
}

class _ArchivedProductsDialogState extends State<_ArchivedProductsDialog> {
  bool _loading = true;
  List<ProductModel> _archived = [];
  String? _restoringId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final items = await widget.store.fetchArchivedProducts() as List<ProductModel>;
    if (!mounted) return;
    setState(() {
      _archived = items;
      _loading = false;
    });
  }

  Future<void> _restore(ProductModel p) async {
    if (_restoringId != null) return;
    setState(() => _restoringId = p.id);
    final res = await widget.store.updateProduct(p.id, {'isActive': true});
    if (!mounted) return;
    setState(() {
      _restoringId = null;
      if (res.success == true) {
        _archived.removeWhere((item) => item.id == p.id);
      }
    });
    widget.onFeedback(res.success == true, res.success == true ? '${p.name} restored to catalog.' : '${res.message}');
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: SizedBox(
        width: 660,
        height: 480,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.restore_from_trash_outlined, color: AppColors.secondaryText),
                      const SizedBox(width: 8),
                      Text('Recycle Bin (Archived Products)', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Archived products are hidden from Product Catalog, POS, and Invoices while preserving historical ledger & invoice records.',
                style: AppTypography.metadata,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _archived.isEmpty
                        ? const Center(child: Text('Recycle Bin is empty.'))
                        : ListView.separated(
                            itemCount: _archived.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final p = _archived[idx];
                              final busy = _restoringId == p.id;
                              return ListTile(
                                dense: true,
                                title: Text('${p.sku}  •  ${p.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                  'Category: ${p.category}  •  Stock: ${p.stockQuantity} ${p.unit}  •  Sell: ${CurrencyFormatter.formatBHD(p.sellingPrice)}',
                                ),
                                trailing: OutlinedButton.icon(
                                  onPressed: busy ? null : () => _restore(p),
                                  icon: busy
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Icon(Icons.restore_outlined, size: 16, color: AppColors.success),
                                  label: const Text('Restore', style: TextStyle(color: AppColors.success)),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
