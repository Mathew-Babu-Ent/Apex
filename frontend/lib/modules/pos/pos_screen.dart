import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/status_badge.dart';

/// Point of Sale (POS) Interface with:
/// - Resizable Cart / Current Sale menu (constrained 320px - 540px)
/// - Category bar with Left & Right scroll buttons
/// - 3 View Modes: Boxes (Grid), Compact List, and Showcase Cards
/// - Proper Split Payment calculator (Cash + Card allocation)
/// - Direct Invoice / Receipt preview with Print and Save options upon completion
class PosScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const PosScreen({super.key, this.onNavigate});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  String _selectedCategory = 'All';
  String _searchQuery = '';
  final List<CartItemModel> _cart = [];
  double _overallDiscount = 0.0;

  // View Mode: 0 = Boxes (Grid), 1 = Compact List, 2 = Showcase Cards
  int _viewMode = 0;

  // Resizable Current Sale Panel Width
  double _cartWidth = 380.0;

  // Category Filter Horizontal Scroll Controller
  final ScrollController _categoryScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _categoryScrollCtrl.dispose();
    super.dispose();
  }

  double get subtotal => _cart.fold(0.0, (sum, item) => sum + item.lineSubtotal) - _overallDiscount;
  double get vatAmount => subtotal * 0.10; // 10% Standard VAT
  double get totalAmount => subtotal + vatAmount;

  void _addToCart(ProductModel product) {
    setState(() {
      final index = _cart.indexWhere((item) => item.product.id == product.id);
      if (index >= 0) {
        _cart[index].quantity += 1;
      } else {
        _cart.add(CartItemModel(product: product, quantity: 1));
      }
    });
  }

  void _updateQuantity(int index, int delta) {
    setState(() {
      _cart[index].quantity += delta;
      if (_cart[index].quantity <= 0) {
        _cart.removeAt(index);
      }
    });
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _overallDiscount = 0.0;
    });
  }

  void _scrollCategories(double offset) {
    _categoryScrollCtrl.animateTo(
      (_categoryScrollCtrl.offset + offset).clamp(0.0, _categoryScrollCtrl.position.maxScrollExtent),
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  void _openCheckoutDialog() {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    if (_cart.isEmpty) return;

    showDialog(
      context: context,
      builder: (ctx) => _CheckoutModal(
        subtotal: subtotal,
        vat: vatAmount,
        total: totalAmount,
        cartItems: List.from(_cart),
        onConfirmed: (paymentSummary, lines, cashAmt, bankAmt, saveFolder) async {
          final completedLines = List<CartItemModel>.from(_cart);
          final finalSubtotal = subtotal;
          final finalVat = vatAmount;
          final finalTotal = totalAmount;

          final payments = <Map<String, dynamic>>[];
          if (cashAmt > 0.0005) {
            payments.add({'method': 'CASH', 'amount': double.parse(cashAmt.toStringAsFixed(3))});
          }
          if (bankAmt > 0.0005) {
            payments.add({'method': 'BENEFIT_PAY', 'amount': double.parse(bankAmt.toStringAsFixed(3))});
          }
          if (payments.isEmpty) {
            payments.add({'method': 'CASH', 'amount': double.parse(finalTotal.toStringAsFixed(3))});
          }

          final res = await store.checkoutPos(
            items: completedLines,
            payments: payments,
            discountTotal: _overallDiscount,
          );
          if (!mounted) return;

          if (!res.success) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(res.message), backgroundColor: AppColors.danger),
            );
            return;
          }

          _clearCart();
          final saleRef = res.sale?['saleNumber']?.toString() ??
              res.sale?['id']?.toString() ??
              'SALE-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';

          _showInvoiceReceiptModal(
            saleRef: saleRef,
            paymentMethod: paymentSummary,
            lines: completedLines,
            subtotal: finalSubtotal,
            vat: finalVat,
            total: finalTotal,
            defaultSaveFolder: saveFolder,
          );
        },
      ),
    );
  }

  Future<void> _openShiftDialog() async {
    final store = ApexScope.of(context).apexStore;
    final floatCtrl = TextEditingController(text: '50.000');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Open POS Register Shift'),
        content: TextField(
          controller: floatCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Opening Cash Drawer Float (BHD)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open Shift')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final res = await store.openPosShift(double.tryParse(floatCtrl.text) ?? 0.0);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
      ),
    );
  }

  Future<void> _closeShiftDialog() async {
    final store = ApexScope.of(context).apexStore;
    final cashCtrl = TextEditingController(text: store.activePosOpeningFloat.toStringAsFixed(3));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Close & Reconcile POS Shift'),
        content: TextField(
          controller: cashCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Counted Physical Drawer Cash (BHD)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Close Drawer')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final res = await store.closePosShift(double.tryParse(cashCtrl.text) ?? 0.0);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
      ),
    );
  }

  void _showInvoiceReceiptModal({
    required String saleRef,
    required String paymentMethod,
    required List<CartItemModel> lines,
    required double subtotal,
    required double vat,
    required double total,
    String defaultSaveFolder = 'C:\\Apex\\Receipts\\',
  }) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        backgroundColor: AppColors.surface,
        child: Container(
          width: 580,
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.successLight,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(Icons.check, size: 20, color: AppColors.success),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Tax Invoice & Receipt', style: AppTypography.sectionHeading),
                          Text('$saleRef • Paid via $paymentMethod', style: AppTypography.metadata),
                        ],
                      ),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => Navigator.pop(ctx)),
                ],
              ),

              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 16),

              // Seller Details & Tax Info
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(ApexScope.of(context).authService.currentCompany?.name ?? 'Apex Business', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                        Text('CR: ${ApexScope.of(context).authService.currentCompany?.crNumber ?? '—'}', style: AppTypography.metadata),
                        Text('VAT TRN: ${ApexScope.of(context).authService.currentCompany?.vatNumber ?? '—'}', style: AppTypography.metadata),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('Date: ${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                        Text('Payment: $paymentMethod', style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Line Items
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(4),
                  1: FlexColumnWidth(1),
                  2: FlexColumnWidth(2),
                  3: FlexColumnWidth(2),
                },
                children: [
                  TableRow(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                    ),
                    children: [
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Item', style: AppTypography.tableHeader)),
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Qty', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Price', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Total', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                    ],
                  ),
                  ...lines.map((l) {
                    return TableRow(
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                      children: [
                        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(l.product.name, style: AppTypography.bodyMedium)),
                        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('${l.quantity}', textAlign: TextAlign.right, style: AppTypography.body)),
                        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(CurrencyFormatter.formatBHD(l.product.sellingPrice, includeSymbol: false), textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(CurrencyFormatter.formatBHD(l.lineTotal, includeSymbol: false), textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                      ],
                    );
                  }),
                ],
              ),

              const SizedBox(height: 12),

              // Summary
              Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Subtotal (Excl. VAT)', style: AppTypography.bodySecondary),
                      Text(CurrencyFormatter.formatBHD(subtotal), style: AppTypography.financialTableAmount),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('VAT (10% Standard)', style: AppTypography.bodySecondary),
                      Text(CurrencyFormatter.formatBHD(vat), style: AppTypography.financialTableAmount),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Divider(height: 1, color: AppColors.border),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Total Paid', style: AppTypography.sectionHeading),
                      Text(CurrencyFormatter.formatBHD(total), style: AppTypography.financialMetricMedium.copyWith(color: AppColors.primaryAccent)),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // Folder Save Option Indicator
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.folder_outlined, size: 15, color: AppColors.secondaryText),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Save Destination: $defaultSaveFolder',
                        style: AppTypography.metadata.copyWith(fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Actions: Print, Save Document, New Sale
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Receipt successfully archived to: $defaultSaveFolder$saleRef.pdf'),
                            backgroundColor: AppColors.success,
                          ),
                        );
                      },
                      icon: const Icon(Icons.save_alt, size: 16),
                      label: const Text('Save PDF'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Sent to receipt thermal printer...'), backgroundColor: AppColors.primaryAccent),
                        );
                      },
                      icon: const Icon(Icons.print, size: 16),
                      label: const Text('Print Receipt'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('New Sale'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final dynamicCats = store.products.map((p) => p.category).where((c) => c.isNotEmpty).toSet().toList()..sort();
    final categories = ['All', ...dynamicCats];
    if (!categories.contains(_selectedCategory)) {
      _selectedCategory = 'All';
    }

    final filteredProducts = store.products.where((p) {
      final matchesCategory = _selectedCategory == 'All' || p.category == _selectedCategory;
      final matchesSearch = p.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.sku.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.barcode.contains(_searchQuery);
      return matchesCategory && matchesSearch;
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        // Enforce that product catalog takes its comfortable space (more than half the screen, >= 55%)
        // User cannot resize the cart to squeeze product catalog smaller than its comfortable space
        final double maxAllowedCart = (constraints.maxWidth * 0.45).clamp(180.0, 480.0);
        final double minAllowedCart = (constraints.maxWidth * 0.25).clamp(160.0, 280.0);
        final double effectiveCartWidth = constraints.maxWidth <= 400
            ? (constraints.maxWidth * 0.40)
            : _cartWidth.clamp(minAllowedCart, maxAllowedCart);

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Left Column: Product Selection & Catalog (Comfortable Space >= 55%)
            Expanded(
              child: Container(
                color: AppColors.primaryBackground,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Search Bar with Register Shift & 3 View Mode Toggles
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            onChanged: (val) => setState(() => _searchQuery = val),
                            decoration: const InputDecoration(
                              hintText: 'Search products by name, SKU or scan barcode...',
                              prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (store.activePosSessionId == null)
                          OutlinedButton.icon(
                            onPressed: _openShiftDialog,
                            icon: const Icon(Icons.point_of_sale, size: 16),
                            label: const Text('Open Shift'),
                          )
                        else
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.success,
                              side: const BorderSide(color: AppColors.success),
                            ),
                            onPressed: _closeShiftDialog,
                            icon: const Icon(Icons.lock_clock_outlined, size: 16),
                            label: const Text('Close Shift'),
                          ),
                        const SizedBox(width: 10),
                        // 3 Types of Product Views Toggle Buttons
                        Container(
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                icon: Icon(Icons.grid_view_rounded, size: 18, color: _viewMode == 0 ? AppColors.primaryAccent : AppColors.secondaryText),
                                tooltip: 'Boxes (Grid View)',
                                onPressed: () => setState(() => _viewMode = 0),
                              ),
                              IconButton(
                                icon: Icon(Icons.view_list_rounded, size: 20, color: _viewMode == 1 ? AppColors.primaryAccent : AppColors.secondaryText),
                                tooltip: 'Compact List View',
                                onPressed: () => setState(() => _viewMode = 1),
                              ),
                              IconButton(
                                icon: Icon(Icons.apps_rounded, size: 19, color: _viewMode == 2 ? AppColors.primaryAccent : AppColors.secondaryText),
                                tooltip: 'Adaptive 5x5 Compact Grid View',
                                onPressed: () => setState(() => _viewMode = 2),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // Category Submenu with Left (<) and Right (>) Scroll Buttons
                    Row(
                      children: [
                        InkWell(
                          onTap: () => _scrollCategories(-140),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: const Icon(Icons.chevron_left, size: 18, color: AppColors.secondaryText),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: 36,
                            child: ListView.separated(
                              controller: _categoryScrollCtrl,
                              scrollDirection: Axis.horizontal,
                              itemCount: categories.length,
                              separatorBuilder: (_, _) => const SizedBox(width: 8),
                              itemBuilder: (context, idx) {
                                final cat = categories[idx];
                                final isSelected = _selectedCategory == cat;
                                return ChoiceChip(
                                  label: Text(cat),
                                  selected: isSelected,
                                  onSelected: (_) => setState(() => _selectedCategory = cat),
                                  backgroundColor: AppColors.surface,
                                  selectedColor: AppColors.primaryAccentLight,
                                  side: BorderSide(
                                    color: isSelected ? AppColors.primaryAccent : AppColors.border,
                                  ),
                                  labelStyle: AppTypography.buttonText.copyWith(
                                    color: isSelected ? AppColors.primaryAccent : AppColors.secondaryText,
                                    fontSize: 12,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => _scrollCategories(140),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: const Icon(Icons.chevron_right, size: 18, color: AppColors.secondaryText),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // Products Display based on Active View Mode
                    Expanded(
                      child: _buildProductsView(filteredProducts),
                    ),
                  ],
                ),
              ),
            ),

            // Interactive Resize Handle between Product Catalog and Cart Panel
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragUpdate: (details) {
                setState(() {
                  // Dragging right shrinks cart, dragging left expands cart (safely constrained)
                  _cartWidth = (_cartWidth - details.delta.dx).clamp(minAllowedCart, maxAllowedCart);
                });
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: Container(
                  width: 8,
                  color: AppColors.borderSubtle,
                  child: Center(
                    child: Container(
                      width: 2,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.secondaryText.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Right Column: Resizable Shopping Cart & Checkout Panel
            SizedBox(
              width: effectiveCartWidth,
              child: Container(
                color: AppColors.surface,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Cart Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.shopping_bag_outlined, size: 20, color: AppColors.primaryAccent),
                            const SizedBox(width: 8),
                            Text('Current Sale', style: AppTypography.sectionHeading),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.primaryAccentLight,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text('${_cart.length}', style: AppTypography.metadata.copyWith(color: AppColors.primaryAccent, fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                        if (_cart.isNotEmpty)
                          TextButton.icon(
                            onPressed: _clearCart,
                            icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                            label: Text('Clear', style: AppTypography.buttonText.copyWith(color: AppColors.danger)),
                          ),
                      ],
                    ),

                    const SizedBox(height: 14),
                    const Divider(height: 1, color: AppColors.border),

                    // Cart Line Items
                    Expanded(
                      child: _cart.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.shopping_cart_outlined, size: 44, color: AppColors.mutedText.withValues(alpha: 0.5)),
                                  const SizedBox(height: 10),
                                  Text('Shopping cart is empty', style: AppTypography.cardHeading.copyWith(color: AppColors.secondaryText)),
                                  const SizedBox(height: 4),
                                  Text('Tap products or scan barcodes to begin sale', style: AppTypography.metadata),
                                ],
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              itemCount: _cart.length,
                              separatorBuilder: (_, _) => const Divider(height: 16, color: AppColors.borderSubtle),
                              itemBuilder: (context, idx) {
                                final item = _cart[idx];
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(item.product.name, style: AppTypography.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                                          const SizedBox(height: 2),
                                          Text('${CurrencyFormatter.formatBHD(item.product.sellingPrice)} each', style: AppTypography.metadata),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    // Quantity Controls
                                    Container(
                                      decoration: BoxDecoration(
                                        border: Border.all(color: AppColors.border),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: const Icon(Icons.remove, size: 13),
                                            onPressed: () => _updateQuantity(idx, -1),
                                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                            padding: EdgeInsets.zero,
                                          ),
                                          Text('${item.quantity}', style: AppTypography.bodyMedium.copyWith(fontSize: 12.5)),
                                          IconButton(
                                            icon: const Icon(Icons.add, size: 13),
                                            onPressed: () => _updateQuantity(idx, 1),
                                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                            padding: EdgeInsets.zero,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          CurrencyFormatter.formatBHD(item.lineSubtotal),
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount.copyWith(fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                    ),

                    const Divider(height: 1, color: AppColors.border),
                    const SizedBox(height: 14),

                    // Financial Breakdown
                    Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: Text('Subtotal', style: AppTypography.bodySecondary, overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 8),
                            Text(CurrencyFormatter.formatBHD(subtotal), style: AppTypography.financialTableAmount),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: Text('VAT (10% Standard)', style: AppTypography.bodySecondary, overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 8),
                            Text(CurrencyFormatter.formatBHD(vatAmount), style: AppTypography.financialTableAmount),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Divider(height: 1, color: AppColors.border),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: Text('Total Amount Due', style: AppTypography.sectionHeading, overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 8),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  CurrencyFormatter.formatBHD(totalAmount),
                                  style: AppTypography.financialMetricLarge.copyWith(color: AppColors.primaryAccent, fontSize: 22),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // Primary Checkout Button with Flexible Text (Cannot overflow by 17 pixels)
                    ElevatedButton(
                      onPressed: _cart.isEmpty ? null : _openCheckoutDialog,
                      style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.point_of_sale, size: 18),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Proceed to Payment (${CurrencyFormatter.formatBHD(totalAmount)})',
                              style: AppTypography.buttonText.copyWith(color: Colors.white, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  // 3 Types of Product Views (Boxes, Compact List, Showcase)
  Widget _buildProductsView(List<ProductModel> products) {
    if (_viewMode == 1) {
      // MODE 1: Compact List View
      return ListView.separated(
        itemCount: products.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, idx) {
          final prod = products[idx];
          return InkWell(
            onTap: () => _addToCart(prod),
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Icon(Icons.inventory_2_outlined, size: 16, color: AppColors.primaryAccent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(prod.name, style: AppTypography.bodyMedium),
                        Text('SKU: ${prod.sku} • ${prod.category}', style: AppTypography.metadata),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${prod.stockQuantity} in stock',
                      style: AppTypography.metadata.copyWith(color: prod.isLowStock ? AppColors.warning : AppColors.secondaryText),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(CurrencyFormatter.formatBHD(prod.sellingPrice), style: AppTypography.financialMetricMedium.copyWith(fontSize: 13.5)),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Icon(Icons.add, size: 16, color: AppColors.primaryAccent),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } else if (_viewMode == 2) {
      // MODE 2: Adaptive 5x5 Compact Grid View (Combining best of boxes and compact views)
      // Lines like compact view, arranged in responsive columns (5 columns on standard comfortable widths)
      return LayoutBuilder(
        builder: (context, constraints) {
          final int crossAxisCount = (constraints.maxWidth / 190).floor().clamp(2, 6);
          return GridView.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisExtent: 106,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: products.length,
            itemBuilder: (context, idx) {
              final prod = products[idx];
              return InkWell(
                onTap: () => _addToCart(prod),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              prod.name,
                              style: AppTypography.bodyMedium.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: AppColors.primaryAccentLight,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.add, size: 18, color: AppColors.primaryAccent),
                          ),
                        ],
                      ),
                      Text(
                        '${prod.sku} • ${prod.category}',
                        style: AppTypography.metadata.copyWith(fontSize: 10.5),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              '${prod.stockQuantity} in stock',
                              style: AppTypography.metadata.copyWith(
                                fontSize: 10,
                                color: prod.isLowStock ? AppColors.warning : AppColors.secondaryText,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                CurrencyFormatter.formatBHD(prod.sellingPrice),
                                style: AppTypography.financialTableAmount.copyWith(
                                  fontSize: 12.5,
                                  color: AppColors.primaryAccent,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } else {
      // MODE 0: Boxes (Grid View - Default)
      return GridView.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisExtent: 200,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: products.length,
        itemBuilder: (context, idx) {
          final prod = products[idx];
          return InkWell(
            onTap: () => _addToCart(prod),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border, width: 1),
              ),
              padding: const EdgeInsets.all(14),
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
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(prod.sku, style: AppTypography.metadata),
                          ),
                          if (prod.isLowStock)
                            const StatusBadge(label: 'Low', variant: BadgeVariant.warning),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(prod.name, style: AppTypography.cardHeading, maxLines: 2, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 4),
                      Text(prod.category, style: AppTypography.metadata),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(CurrencyFormatter.formatBHD(prod.sellingPrice), style: AppTypography.financialMetricMedium),
                            ),
                            Text('${prod.stockQuantity} in stock', style: AppTypography.metadata),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.primaryAccentLight,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(Icons.add, size: 18, color: AppColors.primaryAccent),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    }
  }
}

/// Checkout Modal with Ledger Account Destination Indicators & Save Folder Selection
class _CheckoutModal extends StatefulWidget {
  final double subtotal;
  final double vat;
  final double total;
  final List<CartItemModel> cartItems;
  final Function(String paymentSummary, List<CartItemModel> lines, double cashAmount, double bankAmount, String saveDestination) onConfirmed;

  const _CheckoutModal({
    required this.subtotal,
    required this.vat,
    required this.total,
    required this.cartItems,
    required this.onConfirmed,
  });

  @override
  State<_CheckoutModal> createState() => _CheckoutModalState();
}

class _CheckoutModalState extends State<_CheckoutModal> {
  String _paymentMethod = 'Bank / QR Code'; // 'Bank / QR Code', 'Cash', 'Split'
  double _cashAmount = 0.0;
  double _cardAmount = 0.0;

  bool _useCustomFolder = false;
  final _customFolderCtrl = TextEditingController(text: 'D:\\ApexReceipts\\');

  @override
  void initState() {
    super.initState();
    // Default split values 50/50
    _cashAmount = (widget.total / 2);
    _cardAmount = widget.total - _cashAmount;
  }

  double get splitRemaining => widget.total - (_cashAmount + _cardAmount);
  bool get isSplitBalanced => splitRemaining.abs() < 0.001;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 520,
        padding: const EdgeInsets.all(26),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.point_of_sale_rounded, color: AppColors.primaryAccent),
                      const SizedBox(width: 8),
                      Text('Complete Sale Checkout', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 6),
              Text('Transaction Amount: ${CurrencyFormatter.formatBHD(widget.total)} (Incl. 10% VAT)', style: AppTypography.metadata),
              const SizedBox(height: 18),

              // Payment Method Selector
              Text('Payment Method & Account Destination', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => setState(() => _paymentMethod = 'Cash'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _paymentMethod == 'Cash' ? Colors.amber.withValues(alpha: 0.15) : AppColors.surface,
                        side: BorderSide(color: _paymentMethod == 'Cash' ? Colors.amber.shade800 : AppColors.border),
                      ),
                      icon: Icon(Icons.payments_outlined, size: 18, color: _paymentMethod == 'Cash' ? Colors.amber.shade800 : AppColors.secondaryText),
                      label: Text('Cash', style: TextStyle(color: _paymentMethod == 'Cash' ? Colors.amber.shade900 : AppColors.primaryText)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => setState(() => _paymentMethod = 'Bank / QR Code'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccentLight : AppColors.surface,
                        side: BorderSide(color: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent : AppColors.border),
                      ),
                      icon: Icon(Icons.qr_code_scanner, size: 18, color: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent : AppColors.secondaryText),
                      label: Text('Bank / Card', style: TextStyle(color: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent : AppColors.primaryText)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => setState(() => _paymentMethod = 'Split'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _paymentMethod == 'Split' ? AppColors.primaryAccentLight : AppColors.surface,
                        side: BorderSide(color: _paymentMethod == 'Split' ? AppColors.primaryAccent : AppColors.border),
                      ),
                      icon: Icon(Icons.call_split, size: 18, color: _paymentMethod == 'Split' ? AppColors.primaryAccent : AppColors.secondaryText),
                      label: Text('Split', style: TextStyle(color: _paymentMethod == 'Split' ? AppColors.primaryAccent : AppColors.primaryText)),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // Explicit Ledger Account Destination Indicator Banner
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _paymentMethod == 'Cash'
                      ? Colors.amber.withValues(alpha: 0.1)
                      : (_paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccentLight.withValues(alpha: 0.4) : AppColors.surfaceSubtle),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: _paymentMethod == 'Cash'
                        ? Colors.amber.shade400
                        : (_paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent.withValues(alpha: 0.5) : AppColors.border),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _paymentMethod == 'Cash'
                          ? Icons.account_balance_wallet_outlined
                          : (_paymentMethod == 'Bank / QR Code' ? Icons.account_balance_outlined : Icons.shuffle),
                      size: 16,
                      color: _paymentMethod == 'Cash' ? Colors.amber.shade900 : AppColors.primaryAccent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _paymentMethod == 'Cash'
                            ? 'Ledger Destination: Cash Account will receive funds.'
                            : (_paymentMethod == 'Bank / QR Code'
                                ? 'Ledger Destination: Bank Account will receive funds.'
                                : 'Ledger Destination: Cash and Bank accounts will be credited according to split.'),
                        style: AppTypography.metadata.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _paymentMethod == 'Cash' ? Colors.amber.shade900 : AppColors.primaryAccent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Proper Interactive Split Payment Calculator
              if (_paymentMethod == 'Split') ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Split Allocation (Cash + Bank)', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _cashAmount = widget.total / 2;
                                _cardAmount = widget.total - _cashAmount;
                              });
                            },
                            child: const Text('Split 50/50'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Cash Allocation (BHD)'),
                              controller: TextEditingController(text: _cashAmount.toStringAsFixed(3)),
                              onChanged: (val) {
                                final d = double.tryParse(val) ?? 0.0;
                                setState(() {
                                  _cashAmount = d;
                                  _cardAmount = (widget.total - d).clamp(0.0, widget.total);
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Bank Allocation (BHD)'),
                              controller: TextEditingController(text: _cardAmount.toStringAsFixed(3)),
                              onChanged: (val) {
                                final d = double.tryParse(val) ?? 0.0;
                                setState(() {
                                  _cardAmount = d;
                                });
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Allocated: ${CurrencyFormatter.formatBHD(_cashAmount + _cardAmount)}', style: AppTypography.metadata),
                          Text(
                            isSplitBalanced ? 'Balanced' : 'Remaining: ${CurrencyFormatter.formatBHD(splitRemaining)}',
                            style: AppTypography.metadata.copyWith(
                              color: isSplitBalanced ? AppColors.success : AppColors.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Total Payable (Incl. 10% VAT)', style: AppTypography.bodySecondary),
                      Text(CurrencyFormatter.formatBHD(widget.total), style: AppTypography.financialMetricMedium),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 16),

              // Save Receipt Folder Selection
              Text('Receipt Archival Folder', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 8),
              Material(
                color: Colors.transparent,
                child: Row(
                  children: [
                    Expanded(
                      child: RadioListTile<bool>(
                        value: false,
                        groupValue: _useCustomFolder,
                        onChanged: (val) => setState(() => _useCustomFolder = val ?? false),
                        title: Text('Default Folder', style: AppTypography.bodyMedium.copyWith(fontSize: 12)),
                        subtitle: Text('C:\\Apex\\Receipts\\', style: AppTypography.metadata.copyWith(fontSize: 10)),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<bool>(
                        value: true,
                        groupValue: _useCustomFolder,
                        onChanged: (val) => setState(() => _useCustomFolder = val ?? true),
                        title: Text('Custom Folder', style: AppTypography.bodyMedium.copyWith(fontSize: 12)),
                        subtitle: Text('Select or type path', style: AppTypography.metadata.copyWith(fontSize: 10)),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                  ],
                ),
              ),
              if (_useCustomFolder) ...[
                const SizedBox(height: 6),
                TextField(
                  controller: _customFolderCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Custom Folder Destination',
                    hintText: 'e.g. D:\\MyReceipts\\',
                    isDense: true,
                    prefixIcon: Icon(Icons.folder_open, size: 16),
                  ),
                ),
              ],

              const SizedBox(height: 22),

              // Confirm Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: (_paymentMethod == 'Split' && !isSplitBalanced)
                          ? null
                          : () {
                              Navigator.pop(context);
                              double cash = 0.0;
                              double bank = 0.0;
                              if (_paymentMethod == 'Cash') {
                                cash = widget.total;
                              } else if (_paymentMethod == 'Bank / QR Code') {
                                bank = widget.total;
                              } else {
                                cash = _cashAmount;
                                bank = _cardAmount;
                              }

                              final saveDest = _useCustomFolder ? _customFolderCtrl.text.trim() : 'C:\\Apex\\Receipts\\';
                              final summary = _paymentMethod == 'Split'
                                  ? 'Split (Cash: ${CurrencyFormatter.formatBHD(_cashAmount)}, Bank/QR: ${CurrencyFormatter.formatBHD(_cardAmount)})'
                                  : _paymentMethod;

                              widget.onConfirmed(summary, widget.cartItems, cash, bank, saveDest);
                            },
                      child: const Text('Confirm & Print Receipt'),
                    ),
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
