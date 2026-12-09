import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/esc_pos_helper.dart';
import '../../core/utils/receipt_pdf_helper.dart';
import '../../core/widgets/status_badge.dart';
import '../auth/offline_pin_dialog.dart';
import '../settings/virtual_hardware_simulator.dart';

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
  // When null, all existing categories are shown. Once customized, only pinned tags appear in user-defined order.
  List<String>? _pinnedCategoryTags;
  final List<CartItemModel> _cart = [];
  double _overallDiscount = 0.0;

  // View Mode: 0 = Boxes (Grid), 1 = Compact List, 2 = Showcase Cards
  int _viewMode = 0;

  // Resizable Current Sale Panel Width
  double _cartWidth = 380.0;

  // Category Filter Horizontal Scroll Controller
  final ScrollController _categoryScrollCtrl = ScrollController();
  bool _folderInitialized = false;

  // Hardware Barcode Scanner Buffer
  final StringBuffer _barcodeBuffer = StringBuffer();
  DateTime _lastBarcodeKeyTime = DateTime.now();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleGlobalKeyEvent);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_folderInitialized) {
      _folderInitialized = true;
      ApexScope.of(context).apexStore.ensureDefaultReceiptsFolder();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKeyEvent);
    _categoryScrollCtrl.dispose();
    super.dispose();
  }

  bool _handleGlobalKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;

    // Check if the focus is on a text field (e.g. search box)
    final primaryFocus = FocusManager.instance.primaryFocus;
    final isFocusedOnInput = primaryFocus != null &&
        primaryFocus.context != null &&
        primaryFocus.context!.widget is EditableText;

    // If cashier is actively typing in a text field, let standard typing handle it
    if (isFocusedOnInput) return false;

    final now = DateTime.now();
    final elapsed = now.difference(_lastBarcodeKeyTime).inMilliseconds;
    _lastBarcodeKeyTime = now;

    // Barcode scanners send characters in rapid succession (< 60ms)
    // If more than 200ms passed since last char, clear any stale human keystrokes
    if (elapsed > 200) {
      _barcodeBuffer.clear();
    }

    if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (_barcodeBuffer.length >= 2) {
        final scannedCode = _barcodeBuffer.toString().trim();
        _barcodeBuffer.clear();
        _processScannedBarcode(scannedCode);
        return true;
      }
      return false;
    }

    // Capture printable character
    final char = event.character;
    if (char != null && char.isNotEmpty && RegExp(r'[a-zA-Z0-9\-_]').hasMatch(char)) {
      _barcodeBuffer.write(char);
    }

    return false;
  }

  void _processScannedBarcode(String code) {
    final store = ApexScope.of(context).apexStore;
    final matched = store.products.firstWhere(
      (p) => p.isActive && (p.barcode == code || p.sku.toLowerCase() == code.toLowerCase() || p.id == code),
      orElse: () => ProductModel(
        id: '',
        name: '',
        sku: '',
        barcode: '',
        category: '',
        purchaseCost: 0,
        sellingPrice: 0,
        stockQuantity: 0,
        reorderThreshold: 0,
        unit: '',
        taxRate: 0,
        createdAt: DateTime.now(),
      ),
    );

    if (matched.id.isNotEmpty) {
      _addToCart(matched);
      SystemSound.play(SystemSoundType.click);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Scanned: "${matched.name}" (1x added to cart)'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 1500),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No product found matching barcode / SKU "$code".'),
          backgroundColor: AppColors.warning,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  bool get _hasStockError => _cart.any(
        (item) => item.product.stockQuantity <= 0 || item.quantity > item.product.stockQuantity,
      );
  double get subtotal => _hasStockError ? 0.0 : _cart.fold(0.0, (sum, item) => sum + item.lineSubtotal) - _overallDiscount;
  double get vatAmount => subtotal * 0.10; // 10% Standard VAT
  double get totalAmount => subtotal + vatAmount;

  void _addToCart(ProductModel product) {
    final available = product.stockQuantity;
    final index = _cart.indexWhere((item) => item.product.id == product.id);
    final currentQty = index >= 0 ? _cart[index].quantity : 0;

    if (available <= 0) {
      SystemSound.play(SystemSoundType.alert);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cannot add item. ${product.name} is completely out of stock (0 pcs remaining).'),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    if (currentQty >= available) {
      SystemSound.play(SystemSoundType.alert);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cannot add more. Only $available pcs available in stock for ${product.name}.'),
          backgroundColor: AppColors.warning,
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    setState(() {
      if (index >= 0) {
        _cart[index].quantity += 1;
      } else {
        _cart.add(CartItemModel(product: product, quantity: 1));
      }
    });
  }

  void _showStockLimitWarning(int available, String productName) {
    SystemSound.play(SystemSoundType.alert);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('Stock limit reached. Only $available pcs available for $productName.'),
          backgroundColor: AppColors.warning,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _updateQuantity(int index, int delta) {
    final item = _cart[index];
    final available = item.product.stockQuantity;
    if (delta > 0 && item.quantity >= available) {
      _showStockLimitWarning(available, item.product.name);
      return;
    }
    setState(() {
      _cart[index].quantity += delta;
      if (_cart[index].quantity <= 0) {
        _cart.removeAt(index);
      }
    });
  }

  void _setQuantity(int index, int newQty) {
    if (index < 0 || index >= _cart.length) return;
    if (newQty <= 0) return;
    final item = _cart[index];
    final available = item.product.stockQuantity;
    if (available > 0 && newQty > available) {
      _showStockLimitWarning(available, item.product.name);
    }
    setState(() {
      _cart[index].quantity = newQty;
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

  void _openCheckoutDialog() async {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;
    final company = scope.authService.currentCompany;
    if (_cart.isEmpty) return;

    // Early validation: ensure all cart items have sufficient stock
    for (final item in _cart) {
      final catalogItem = store.products.firstWhere(
        (p) => p.id == item.product.id,
        orElse: () => item.product,
      );
      if (catalogItem.stockQuantity <= 0) {
        SystemSound.play(SystemSoundType.alert);
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Cannot checkout. "${item.product.name}" is completely out of stock.',
              ),
              backgroundColor: AppColors.danger,
              duration: const Duration(seconds: 3),
            ),
          );
        return;
      }
      if (item.quantity > catalogItem.stockQuantity) {
        SystemSound.play(SystemSoundType.alert);
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Cannot checkout. Cart has ${item.quantity} pcs of "${item.product.name}", but only ${catalogItem.stockQuantity} pcs are in stock.',
              ),
              backgroundColor: AppColors.danger,
              duration: const Duration(seconds: 3),
            ),
          );
        return;
      }
    }

    final resolvedDefaultFolder = await store.ensureDefaultReceiptsFolder();
    if (!mounted) return;

    Map<String, dynamic>? receiptData;

    final completed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CheckoutModal(
        subtotal: subtotal,
        vat: vatAmount,
        total: totalAmount,
        cartItems: List.from(_cart),
        customers: store.customers,
        defaultFolder: resolvedDefaultFolder,
        onFolderPicked: (picked) => store.setPosReceiptsFolder(picked),
        onConfirmed: (paymentSummary, lines, cashAmt, bankAmt, tabCustomer, saveFolder) async {
          final completedLines = List<CartItemModel>.from(_cart);
          final finalSubtotal = subtotal;
          final finalVat = vatAmount;
          final finalTotal = totalAmount;

          final payments = <Map<String, dynamic>>[];
          if (tabCustomer != null) {
            payments.add({'method': 'CREDIT', 'amount': double.parse(finalTotal.toStringAsFixed(3))});
          } else {
            if (cashAmt > 0.0005) {
              payments.add({'method': 'CASH', 'amount': double.parse(cashAmt.toStringAsFixed(3))});
            }
            if (bankAmt > 0.0005) {
              payments.add({'method': 'BENEFIT_PAY', 'amount': double.parse(bankAmt.toStringAsFixed(3))});
            }
            if (payments.isEmpty) {
              payments.add({'method': 'CASH', 'amount': double.parse(finalTotal.toStringAsFixed(3))});
            }
          }

          final res = await store.checkoutPos(
            items: completedLines,
            payments: payments,
            customerId: tabCustomer?.id,
            discountTotal: _overallDiscount,
          );
          if (!mounted) return false;

          if (!res.success) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(res.message), backgroundColor: AppColors.danger),
            );
            return false;
          }

          _clearCart();
          final saleRef = res.sale?['saleNumber']?.toString() ??
              res.sale?['receiptNumber']?.toString() ??
              'REC-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
          final now = DateTime.now();
          final dateStr =
              '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

          final pdfBytes = ReceiptPdfHelper.buildReceiptPdf(
            companyName: company?.name ?? 'Apex Business',
            crNumber: company?.crNumber,
            vatNumber: company?.vatNumber,
            documentTitle: 'TAX INVOICE & RECEIPT',
            documentNumber: saleRef,
            dateStr: dateStr,
            partyLabel: tabCustomer != null ? '${tabCustomer.name} (Tab)' : 'Walk-in Customer',
            paymentMethod: paymentSummary,
            lines: completedLines
                .map((l) => PdfReceiptLine(
                      description: l.product.name,
                      quantity: l.quantity.toDouble(),
                      unitPrice: l.product.sellingPrice,
                      lineTotal: l.lineTotal,
                    ))
                .toList(),
            subtotal: finalSubtotal,
            taxTotal: finalVat,
            total: finalTotal,
          );

          String savedPath = '';
          try {
            savedPath = await PlatformHelper.saveFileToDirectory(
              saveFolder,
              '$saleRef.pdf',
              pdfBytes,
            );
          } catch (_) {
            savedPath = '';
          }

          receiptData = {
            'saleRef': saleRef,
            'paymentSummary': paymentSummary,
            'completedLines': completedLines,
            'finalSubtotal': finalSubtotal,
            'finalVat': finalVat,
            'finalTotal': finalTotal,
            'saveFolder': saveFolder,
            'pdfBytes': pdfBytes,
            'savedPath': savedPath,
            'partyLabel': tabCustomer != null ? '${tabCustomer.name} (Tab)' : 'Walk-in Customer',
          };

          return true;
        },
      ),
    );

    if (completed == true && receiptData != null && mounted) {
      final savedPath = receiptData!['savedPath'] as String;
      final saleRef = receiptData!['saleRef'] as String;
      final paymentSummary = receiptData!['paymentSummary'] as String;
      final completedLines = receiptData!['completedLines'] as List<CartItemModel>;
      final finalSubtotal = receiptData!['finalSubtotal'] as double;
      final finalVat = receiptData!['finalVat'] as double;
      final finalTotal = receiptData!['finalTotal'] as double;
      final hw = scope.hardwareService;

      // Auto-kick cash drawer on Cash checkout
      if (paymentSummary.toLowerCase().contains('cash')) {
        hw.isAutoKickDrawerEnabled().then((kick) {
          if (kick) hw.kickCashDrawer();
        });
      }

      // Auto-print receipt if enabled
      hw.isAutoPrintEnabled().then((autoPrint) async {
        if (autoPrint) {
          final company = scope.authService.currentCompany;
          final escposBytes = EscPosHelper.buildReceiptBytes(
            companyName: company?.name ?? 'Zygard Inc.',
            crNumber: company?.crNumber,
            vatNumber: company?.vatNumber,
            address: company?.address,
            phone: company?.phone,
            receiptNumber: saleRef,
            date: DateTime.now(),
            cashierName: scope.authService.currentUser?.fullName ?? 'Cashier',
            items: completedLines.map((l) => (
              name: l.product.name,
              qty: l.quantity,
              unitPrice: l.product.sellingPrice,
              total: l.lineTotal,
            )).toList(),
            subtotal: finalSubtotal,
            taxAmount: finalVat,
            total: finalTotal,
            paymentMethod: paymentSummary,
            kickCashDrawer: false,
          );
          await hw.sendRawBytes(escposBytes);
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            savedPath.isNotEmpty
                ? 'Sale $saleRef completed & saved to $savedPath'
                : 'Sale $saleRef completed and posted to Sales Invoices & Ledger.',
          ),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );

      _showInvoiceReceiptModal(
        saleRef: saleRef,
        paymentMethod: paymentSummary,
        lines: completedLines,
        subtotal: finalSubtotal,
        vat: finalVat,
        total: finalTotal,
        defaultSaveFolder: receiptData!['saveFolder'] as String,
        pdfBytes: receiptData!['pdfBytes'] as Uint8List,
        savedFilePath: savedPath,
        partyLabel: receiptData!['partyLabel'] as String,
      );
    }
  }

  Future<void> _openShiftDialog() async {
    final store = ApexScope.of(context).apexStore;
    final floatCtrl = TextEditingController(text: '50.000');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Open POS Register Shift'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Opening a cashier shift logs your starting cash drawer float so when you close the shift, Apex compares expected drawer cash (Opening Float + Cash Sales) against your physical cash count to detect any overage or shortage.',
                style: AppTypography.metadata,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: floatCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Opening Cash Drawer Float (BHD)'),
              ),
            ],
          ),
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
    setState(() {});
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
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
    setState(() {});
    if (res.success) {
      SystemSound.play(SystemSoundType.click);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openReceiptsAndReturnsDialog() async {
    await PosReceiptsReturnModal.show(context);
  }

  void _lockRegister() async {
    final scope = ApexScope.of(context);
    final savedPin = await scope.authService.tokenStore.readOfflinePin() ?? '1234';
    if (!mounted) return;

    final unlocked = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => OfflinePinDialog(
        title: 'Register Locked',
        subtitle: 'Enter 4-digit Cashier PIN to resume selling',
        onValidatePin: (entered) async {
          return entered == savedPin;
        },
      ),
    );

    if (unlocked == true && mounted) {
      SystemSound.play(SystemSoundType.click);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Register unlocked successfully.'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _showInvoiceReceiptModal({
    required String saleRef,
    required String paymentMethod,
    required List<CartItemModel> lines,
    required double subtotal,
    required double vat,
    required double total,
    required String defaultSaveFolder,
    required Uint8List pdfBytes,
    String savedFilePath = '',
    String partyLabel = 'Walk-in Customer',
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
                crossAxisAlignment: CrossAxisAlignment.start,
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
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tax Invoice & Receipt', style: AppTypography.sectionHeading),
                        const SizedBox(height: 2),
                        Text(
                          '$saleRef • Paid via $paymentMethod',
                          style: AppTypography.metadata,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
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
                        savedFilePath.isNotEmpty
                            ? 'Saved PDF: $savedFilePath'
                            : 'Save Destination: $defaultSaveFolder ($partyLabel)',
                        style: AppTypography.metadata.copyWith(fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Actions: Save PDF, Print / Open PDF, New Sale
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final path = await PlatformHelper.saveFileToDirectory(
                          defaultSaveFolder,
                          '$saleRef.pdf',
                          pdfBytes,
                        );
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Receipt PDF saved: $path'),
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
                      onPressed: () async {
                        final hw = ApexScope.of(context).hardwareService;
                        final company = ApexScope.of(context).authService.currentCompany;
                        final escposBytes = EscPosHelper.buildReceiptBytes(
                          companyName: company?.name ?? 'Zygard Inc.',
                          crNumber: company?.crNumber,
                          vatNumber: company?.vatNumber,
                          address: company?.address,
                          phone: company?.phone,
                          receiptNumber: saleRef,
                          date: DateTime.now(),
                          cashierName: ApexScope.of(context).authService.currentUser?.fullName ?? 'Cashier',
                          items: lines.map((l) => (
                            name: l.product.name,
                            qty: l.quantity,
                            unitPrice: l.product.sellingPrice,
                            total: l.lineTotal,
                          )).toList(),
                          subtotal: subtotal,
                          taxAmount: vat,
                          total: total,
                          paymentMethod: paymentMethod,
                          kickCashDrawer: false,
                        );

                        final printed = await hw.sendRawBytes(escposBytes);
                        String openedPath = '';
                        if (!printed) {
                          // Fallback to opening system print dialog
                          openedPath = savedFilePath.isNotEmpty
                              ? savedFilePath
                              : await PlatformHelper.saveFileToDirectory(
                                  defaultSaveFolder,
                                  '$saleRef.pdf',
                                  pdfBytes,
                                );
                          await PlatformHelper.writeTempAttachmentAndOpen('$saleRef.pdf', pdfBytes);
                        }
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(printed
                                ? 'Receipt printed to thermal printer.'
                                : 'Opened $openedPath for system printing.'),
                            backgroundColor: printed ? AppColors.success : AppColors.primaryAccent,
                          ),
                        );
                      },
                      icon: const Icon(Icons.print, size: 16),
                      label: const Text('Print Receipt'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final hw = ApexScope.of(context).hardwareService;
                        await hw.kickCashDrawer();
                        SystemSound.play(SystemSoundType.click);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Cash drawer kick pulse sent to DK port.'),
                            backgroundColor: AppColors.primaryAccent,
                            behavior: SnackBarBehavior.floating,
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                      icon: const Icon(Icons.point_of_sale, size: 16),
                      label: const Text('Drawer'),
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

  void _openCustomizeCategoryTagsDialog(List<String> allAvailableCategories) {
    final initialTags = List<String>.from(_pinnedCategoryTags ?? allAvailableCategories);
    final tagSearchCtrl = TextEditingController();
    final tagFocusNode = FocusNode();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.tune_rounded, color: AppColors.primaryAccent, size: 22),
                SizedBox(width: 8),
                Text('Customize Category Filter Tags'),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Choose which categories appear in your POS filter bar and arrange their order. Removing a tag only hides it from this bar.',
                      style: AppTypography.bodySecondary,
                    ),
                    const SizedBox(height: 16),
                    Text('ADD CATEGORY TAG', style: AppTypography.tableHeader),
                    const SizedBox(height: 8),
                    RawAutocomplete<String>(
                      textEditingController: tagSearchCtrl,
                      focusNode: tagFocusNode,
                      optionsBuilder: (TextEditingValue textEditingValue) {
                        final q = textEditingValue.text.trim().toLowerCase();
                        if (q.isEmpty) return const Iterable<String>.empty();
                        return allAvailableCategories
                            .where((c) => !initialTags.contains(c) && c.toLowerCase().contains(q))
                            .take(7);
                      },
                      onSelected: (String selection) {
                        tagSearchCtrl.clear();
                        setModalState(() {
                          if (!initialTags.contains(selection)) {
                            initialTags.add(selection);
                          }
                        });
                      },
                      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                        return TextField(
                          controller: controller,
                          focusNode: focusNode,
                          onChanged: (_) => setModalState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Search category to add...',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: controller.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 16),
                                    onPressed: () {
                                      controller.clear();
                                      setModalState(() {});
                                    },
                                  )
                                : null,
                          ),
                        );
                      },
                      optionsViewBuilder: (context, onSelected, options) {
                        return Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(8),
                            color: AppColors.surface,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 280, maxWidth: 440),
                              child: ListView.separated(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                shrinkWrap: true,
                                itemCount: options.length,
                                separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.borderSubtle),
                                itemBuilder: (context, index) {
                                  final cat = options.elementAt(index);
                                  return ListTile(
                                    dense: true,
                                    leading: const Icon(Icons.label_outline, size: 16, color: AppColors.secondaryText),
                                    title: Text(cat, style: AppTypography.bodyMedium),
                                    trailing: const Icon(Icons.add_circle_outline, size: 18, color: AppColors.primaryAccent),
                                    onTap: () => onSelected(cat),
                                  );
                                },
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Text('ACTIVE FILTER TAGS (ORDERED)', style: AppTypography.tableHeader),
                    const SizedBox(height: 8),
                    // 'All' is always pinned first and cannot be removed or reordered
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.push_pin_outlined, size: 15, color: AppColors.primaryAccent),
                          const SizedBox(width: 8),
                          Expanded(child: Text('All', style: AppTypography.bodyMedium)),
                          Text('Pinned', style: AppTypography.metadata),
                        ],
                      ),
                    ),
                    if (initialTags.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No category tags pinned yet. Search above to add.',
                          style: AppTypography.bodySecondary,
                        ),
                      )
                    else
                      ...List.generate(initialTags.length, (idx) {
                        final tag = initialTags[idx];
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(child: Text(tag, style: AppTypography.bodyMedium)),
                              IconButton(
                                icon: const Icon(Icons.arrow_upward, size: 16),
                                tooltip: 'Move Up',
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                padding: EdgeInsets.zero,
                                onPressed: idx == 0
                                    ? null
                                    : () => setModalState(() {
                                          final item = initialTags.removeAt(idx);
                                          initialTags.insert(idx - 1, item);
                                        }),
                              ),
                              IconButton(
                                icon: const Icon(Icons.arrow_downward, size: 16),
                                tooltip: 'Move Down',
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                padding: EdgeInsets.zero,
                                onPressed: idx == initialTags.length - 1
                                    ? null
                                    : () => setModalState(() {
                                          final item = initialTags.removeAt(idx);
                                          initialTags.insert(idx + 1, item);
                                        }),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 17, color: AppColors.danger),
                                tooltip: 'Remove Tag',
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                padding: EdgeInsets.zero,
                                onPressed: () => setModalState(() => initialTags.removeAt(idx)),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  setState(() => _pinnedCategoryTags = initialTags);
                  Navigator.pop(ctx);
                },
                child: const Text('Save Filter Tags'),
              ),
            ],
          );
        },
      ),
    ).then((_) {
      tagSearchCtrl.dispose();
      tagFocusNode.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = ApexScope.of(context);
    final store = scope.apexStore;

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final activeProducts = store.products.where((p) => p.isActive).toList();
        final allAvailableCats = <String>{
          ...store.productCategories.map((c) => c.name).where((c) => c.isNotEmpty),
          ...activeProducts.map((p) => p.category).where((c) => c.isNotEmpty),
        }.toList()
          ..sort();
        final activeTags = _pinnedCategoryTags == null
            ? allAvailableCats
            : _pinnedCategoryTags!.where((t) => allAvailableCats.contains(t)).toList();
        final categories = ['All', ...activeTags];
        if (!categories.contains(_selectedCategory)) {
          _selectedCategory = 'All';
        }

        final filteredProducts = activeProducts.where((p) {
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
                    // Stretches search bar on wide panes and pins action buttons to the right; wraps safely on narrow panes.
                    LayoutBuilder(
                      builder: (context, barConstraints) {
                        final searchField = TextField(
                          onChanged: (val) => setState(() => _searchQuery = val),
                          decoration: const InputDecoration(
                            hintText: 'Search products by name, SKU or scan barcode...',
                            prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                          ),
                        );

                        final actionButtons = <Widget>[
                          if (store.activePosSessionId == null)
                            Tooltip(
                              message:
                                  'Start a cashier register shift with your opening cash drawer float so Close Shift can reconcile cash sales vs physical drawer count.',
                              child: OutlinedButton.icon(
                                onPressed: _openShiftDialog,
                                icon: const Icon(Icons.point_of_sale, size: 16),
                                label: const Text('Open Shift'),
                              ),
                            )
                          else
                            Tooltip(
                              message:
                                  'Shift active (Float ${CurrencyFormatter.formatBHD(store.activePosOpeningFloat)}). Click to count cash & reconcile drawer.',
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.success,
                                  side: const BorderSide(color: AppColors.success),
                                ),
                                onPressed: _closeShiftDialog,
                                icon: const Icon(Icons.lock_clock_outlined, size: 16),
                                label: const Text('Close Shift'),
                              ),
                            ),
                          Tooltip(
                            message: 'View recent POS receipts and process full or partial customer returns & refunds.',
                            child: OutlinedButton.icon(
                              onPressed: _openReceiptsAndReturnsDialog,
                              icon: const Icon(Icons.assignment_return_outlined, size: 16),
                              label: const Text('Returns'),
                            ),
                          ),
                          Tooltip(
                            message: 'Lock Register: Requires 4-digit Cashier PIN to resume selling.',
                            child: OutlinedButton.icon(
                              onPressed: _lockRegister,
                              icon: const Icon(Icons.lock_outline, size: 16),
                              label: const Text('Lock'),
                            ),
                          ),
                          Tooltip(
                            message: 'POS Hardware & Virtual Device Simulator: Test Epson TM-T20 thermal printer, cash drawer kick, and barcode scanner.',
                            child: OutlinedButton.icon(
                              onPressed: () => VirtualHardwareSimulator.show(
                                context,
                                onBarcodeScanned: (prod) => _addToCart(prod),
                              ),
                              icon: const Icon(Icons.devices, size: 16),
                              label: const Text('Hardware'),
                            ),
                          ),
                          Container(
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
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
                        ];

                        if (barConstraints.maxWidth >= 680) {
                          return Row(
                            children: [
                              Expanded(child: searchField),
                              const SizedBox(width: 12),
                              for (int i = 0; i < actionButtons.length; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                actionButtons[i],
                              ],
                            ],
                          );
                        }

                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(width: 260, child: searchField),
                            ...actionButtons,
                          ],
                        );
                      },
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
                        const SizedBox(width: 8),
                        Tooltip(
                          message: 'Customize Filter Tags',
                          child: InkWell(
                            onTap: () => _openCustomizeCategoryTagsDialog(allAvailableCats),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: const Icon(Icons.tune_rounded, size: 18, color: AppColors.primaryAccent),
                            ),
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
                                final exceedsStock = item.product.stockQuantity <= 0 || item.quantity > item.product.stockQuantity;
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(item.product.name, style: AppTypography.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                                          const SizedBox(height: 2),
                                          Text(
                                            exceedsStock
                                                ? 'Only ${item.product.stockQuantity} in stock'
                                                : '${CurrencyFormatter.formatBHD(item.product.sellingPrice)} each',
                                            style: exceedsStock
                                                ? AppTypography.metadata.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600)
                                                : AppTypography.metadata,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    // Quantity Controls (editable numeric input > 0, plus - / + buttons)
                                    Container(
                                      decoration: BoxDecoration(
                                        border: Border.all(color: exceedsStock ? AppColors.danger : AppColors.border),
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
                                          _CartQuantityField(
                                            key: ValueKey('cart-qty-${item.product.id}'),
                                            quantity: item.quantity,
                                            onSubmittedQty: (qty) => _setQuantity(idx, qty),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.add, size: 13),
                                            onPressed: (item.product.stockQuantity > 0 && item.quantity >= item.product.stockQuantity)
                                                ? null
                                                : () => _updateQuantity(idx, 1),
                                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                            padding: EdgeInsets.zero,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    SizedBox(
                                      width: 84,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          exceedsStock ? '—' : CurrencyFormatter.formatBHD(item.lineSubtotal),
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount.copyWith(
                                            fontSize: 12,
                                            color: exceedsStock ? AppColors.danger : null,
                                          ),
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
                            Text(
                              _hasStockError ? '—' : CurrencyFormatter.formatBHD(subtotal),
                              style: AppTypography.financialTableAmount,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: Text('VAT (10% Standard)', style: AppTypography.bodySecondary, overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 8),
                            Text(
                              _hasStockError ? '—' : CurrencyFormatter.formatBHD(vatAmount),
                              style: AppTypography.financialTableAmount,
                            ),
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
                                  _hasStockError ? '—' : CurrencyFormatter.formatBHD(totalAmount),
                                  style: AppTypography.financialMetricLarge.copyWith(
                                    color: _hasStockError ? AppColors.danger : AppColors.primaryAccent,
                                    fontSize: 22,
                                  ),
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
                              _hasStockError
                                  ? 'Proceed to Payment'
                                  : 'Proceed to Payment (${CurrencyFormatter.formatBHD(totalAmount)})',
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
                      prod.stockQuantity <= 0 ? 'Out of stock' : '${prod.stockQuantity} in stock',
                      style: AppTypography.metadata.copyWith(
                        color: prod.stockQuantity <= 0
                            ? AppColors.danger
                            : (prod.isLowStock ? AppColors.warning : AppColors.secondaryText),
                        fontWeight: prod.stockQuantity <= 0 ? FontWeight.w600 : FontWeight.normal,
                      ),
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
                              prod.stockQuantity <= 0 ? 'Out of stock' : '${prod.stockQuantity} in stock',
                              style: AppTypography.metadata.copyWith(
                                fontSize: 10,
                                color: prod.stockQuantity <= 0
                                    ? AppColors.danger
                                    : (prod.isLowStock ? AppColors.warning : AppColors.secondaryText),
                                fontWeight: prod.stockQuantity <= 0 ? FontWeight.w600 : FontWeight.normal,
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
                          if (prod.stockQuantity <= 0)
                            const StatusBadge(label: 'Out of Stock', variant: BadgeVariant.danger)
                          else if (prod.isLowStock)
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
                            Text(
                              prod.stockQuantity <= 0 ? 'Out of stock' : '${prod.stockQuantity} in stock',
                              style: AppTypography.metadata.copyWith(
                                color: prod.stockQuantity <= 0 ? AppColors.danger : AppColors.secondaryText,
                                fontWeight: prod.stockQuantity <= 0 ? FontWeight.w600 : FontWeight.normal,
                              ),
                            ),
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

/// Checkout Modal with Ledger Account Destination Indicators, Customer Tab Option & Real Folder Picker
class _CheckoutModal extends StatefulWidget {
  final double subtotal;
  final double vat;
  final double total;
  final List<CartItemModel> cartItems;
  final List<CustomerModel> customers;
  final String defaultFolder;
  final Future<void> Function(String folderPath) onFolderPicked;
  final Future<bool> Function(
    String paymentSummary,
    List<CartItemModel> lines,
    double cashAmount,
    double bankAmount,
    CustomerModel? tabCustomer,
    String saveDestination,
  ) onConfirmed;

  const _CheckoutModal({
    required this.subtotal,
    required this.vat,
    required this.total,
    required this.cartItems,
    required this.customers,
    required this.defaultFolder,
    required this.onFolderPicked,
    required this.onConfirmed,
  });

  @override
  State<_CheckoutModal> createState() => _CheckoutModalState();
}

class _CheckoutModalState extends State<_CheckoutModal> {
  String _paymentMethod = 'Bank / QR Code'; // 'Bank / QR Code', 'Cash', 'Split', 'Tab'
  double _cashAmount = 0.0;
  double _cardAmount = 0.0;
  CustomerModel? _selectedTabCustomer;

  bool _useCustomFolder = false;
  late TextEditingController _customFolderCtrl;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _cashAmount = widget.total / 2;
    _cardAmount = widget.total - _cashAmount;
    _customFolderCtrl = TextEditingController(text: widget.defaultFolder);
    final tabFirst = widget.customers.where((c) => c.category == 'TAB').toList();
    if (tabFirst.isNotEmpty) {
      _selectedTabCustomer = tabFirst.first;
    } else if (widget.customers.isNotEmpty) {
      _selectedTabCustomer = widget.customers.first;
    }
  }

  @override
  void dispose() {
    _customFolderCtrl.dispose();
    super.dispose();
  }

  double get splitRemaining => widget.total - (_cashAmount + _cardAmount);
  bool get isSplitBalanced => splitRemaining.abs() < 0.001;

  @override
  Widget build(BuildContext context) {
    final sortedCustomers = [
      ...widget.customers.where((c) => c.category == 'TAB'),
      ...widget.customers.where((c) => c.category != 'TAB'),
    ];
    final bool canConfirm = !_isSubmitting &&
        (_paymentMethod != 'Split' || isSplitBalanced) &&
        (_paymentMethod != 'Tab' || _selectedTabCustomer != null);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 560,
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
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Transaction Amount: ${CurrencyFormatter.formatBHD(widget.total)} (Incl. 10% VAT)',
                style: AppTypography.metadata,
              ),
              const SizedBox(height: 18),

              Text('Payment Method & Account Destination', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _paymentMethod = 'Cash'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _paymentMethod == 'Cash' ? Colors.amber.withValues(alpha: 0.15) : AppColors.surface,
                      side: BorderSide(color: _paymentMethod == 'Cash' ? Colors.amber.shade800 : AppColors.border),
                    ),
                    icon: Icon(Icons.payments_outlined, size: 17, color: _paymentMethod == 'Cash' ? Colors.amber.shade800 : AppColors.secondaryText),
                    label: Text('Cash', style: TextStyle(color: _paymentMethod == 'Cash' ? Colors.amber.shade900 : AppColors.primaryText)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _paymentMethod = 'Bank / QR Code'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccentLight : AppColors.surface,
                      side: BorderSide(color: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent : AppColors.border),
                    ),
                    icon: Icon(Icons.qr_code_scanner, size: 17, color: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent : AppColors.secondaryText),
                    label: Text('Bank / Card', style: TextStyle(color: _paymentMethod == 'Bank / QR Code' ? AppColors.primaryAccent : AppColors.primaryText)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _paymentMethod = 'Split'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _paymentMethod == 'Split' ? AppColors.primaryAccentLight : AppColors.surface,
                      side: BorderSide(color: _paymentMethod == 'Split' ? AppColors.primaryAccent : AppColors.border),
                    ),
                    icon: Icon(Icons.call_split, size: 17, color: _paymentMethod == 'Split' ? AppColors.primaryAccent : AppColors.secondaryText),
                    label: Text('Split', style: TextStyle(color: _paymentMethod == 'Split' ? AppColors.primaryAccent : AppColors.primaryText)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _paymentMethod = 'Tab'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _paymentMethod == 'Tab' ? AppColors.warningLight : AppColors.surface,
                      side: BorderSide(color: _paymentMethod == 'Tab' ? AppColors.warning : AppColors.border),
                    ),
                    icon: Icon(Icons.receipt_long_outlined, size: 17, color: _paymentMethod == 'Tab' ? AppColors.warning : AppColors.secondaryText),
                    label: Text('Customer Tab', style: TextStyle(color: _paymentMethod == 'Tab' ? AppColors.warning : AppColors.primaryText)),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // Explicit Ledger Account Destination Banner
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _paymentMethod == 'Cash'
                      ? Colors.amber.withValues(alpha: 0.1)
                      : _paymentMethod == 'Tab'
                          ? AppColors.warningLight
                          : AppColors.primaryAccentLight.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: _paymentMethod == 'Cash'
                        ? Colors.amber.shade400
                        : _paymentMethod == 'Tab'
                            ? AppColors.warningBorder
                            : AppColors.primaryAccent.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _paymentMethod == 'Cash'
                          ? Icons.account_balance_wallet_outlined
                          : _paymentMethod == 'Tab'
                              ? Icons.person_pin_outlined
                              : Icons.account_balance_outlined,
                      size: 16,
                      color: _paymentMethod == 'Cash'
                          ? Colors.amber.shade900
                          : _paymentMethod == 'Tab'
                              ? AppColors.warning
                              : AppColors.primaryAccent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _paymentMethod == 'Cash'
                            ? 'Ledger: Cash increases & Sales Invoice added automatically.'
                            : _paymentMethod == 'Bank / QR Code'
                                ? 'Ledger: Bank increases & Sales Invoice added automatically.'
                                : _paymentMethod == 'Split'
                                    ? 'Ledger: Cash + Bank split & Sales Invoice created.'
                                    : 'Ledger: Customer Receivable / Tab increases & unpaid Sales Invoice added.',
                        style: AppTypography.metadata.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _paymentMethod == 'Cash'
                              ? Colors.amber.shade900
                              : _paymentMethod == 'Tab'
                                  ? AppColors.warning
                                  : AppColors.primaryAccent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (_paymentMethod == 'Tab') ...[
                const SizedBox(height: 14),
                if (sortedCustomers.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.dangerLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'No customers found. Create a Customer (category: Tabs) in the Customers screen first.',
                    ),
                  )
                else
                  DropdownButtonFormField<CustomerModel>(
                    initialValue: _selectedTabCustomer,
                    decoration: const InputDecoration(labelText: 'Select Customer Tab *'),
                    items: sortedCustomers
                        .map(
                          (c) => DropdownMenuItem(
                            value: c,
                            child: Text(
                              '${c.name} [${c.categoryDisplayLabel}] (Rec: ${CurrencyFormatter.formatBHD(c.receivablesBalance)})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) => setState(() => _selectedTabCustomer = val),
                  ),
              ],

              const SizedBox(height: 16),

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
                                setState(() => _cardAmount = d);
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

              // Save Receipt Folder Selection + Real File Explorer Folder Picker
              Text('Invoice / Receipt Save Folder', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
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
                        subtitle: Text(widget.defaultFolder, style: AppTypography.metadata.copyWith(fontSize: 10), overflow: TextOverflow.ellipsis),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<bool>(
                        value: true,
                        groupValue: _useCustomFolder,
                        onChanged: (val) => setState(() => _useCustomFolder = val ?? true),
                        title: Text('Choose Folder', style: AppTypography.bodyMedium.copyWith(fontSize: 12)),
                        subtitle: Text('Browse in File Explorer', style: AppTypography.metadata.copyWith(fontSize: 10)),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                  ],
                ),
              ),
              if (_useCustomFolder) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customFolderCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Invoices / Receipts Folder',
                          isDense: true,
                          prefixIcon: Icon(Icons.folder_open, size: 16),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await PlatformHelper.pickDirectory(
                          initialDirectory: _customFolderCtrl.text.trim(),
                        );
                        if (picked != null && mounted) {
                          setState(() => _customFolderCtrl.text = picked);
                          await widget.onFolderPicked(picked);
                        }
                      },
                      icon: const Icon(Icons.folder_outlined, size: 16),
                      label: const Text('Browse'),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: !canConfirm
                          ? null
                          : () async {
                              setState(() => _isSubmitting = true);
                              double cash = 0.0;
                              double bank = 0.0;
                              CustomerModel? tabCust;
                              if (_paymentMethod == 'Cash') {
                                cash = widget.total;
                              } else if (_paymentMethod == 'Bank / QR Code') {
                                bank = widget.total;
                              } else if (_paymentMethod == 'Split') {
                                cash = _cashAmount;
                                bank = _cardAmount;
                              } else {
                                tabCust = _selectedTabCustomer;
                              }

                              final saveDest = _useCustomFolder
                                  ? _customFolderCtrl.text.trim()
                                  : widget.defaultFolder;
                              final summary = _paymentMethod == 'Split'
                                  ? 'Split (Cash: ${CurrencyFormatter.formatBHD(_cashAmount)}, Bank/QR: ${CurrencyFormatter.formatBHD(_cardAmount)})'
                                  : _paymentMethod == 'Tab'
                                      ? 'Customer Tab (${tabCust?.name ?? ""})'
                                      : _paymentMethod;

                              final ok = await widget.onConfirmed(
                                summary,
                                widget.cartItems,
                                cash,
                                bank,
                                tabCust,
                                saveDest,
                              );
                              if (!context.mounted) return;
                              if (ok) {
                                SystemSound.play(SystemSoundType.click);
                                Navigator.pop(context, true);
                              } else {
                                setState(() => _isSubmitting = false);
                              }
                            },
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.print_outlined, size: 17),
                      label: Text(_isSubmitting ? 'Processing...' : 'Confirm & Print Receipt'),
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

/// Inline numeric quantity editor for POS cart items (enforces quantity > 0).
class _CartQuantityField extends StatefulWidget {
  final int quantity;
  final ValueChanged<int> onSubmittedQty;

  const _CartQuantityField({
    super.key,
    required this.quantity,
    required this.onSubmittedQty,
  });

  @override
  State<_CartQuantityField> createState() => _CartQuantityFieldState();
}

class _CartQuantityFieldState extends State<_CartQuantityField> {
  late final TextEditingController _ctrl;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.quantity}');
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant _CartQuantityField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.quantity != oldWidget.quantity && !_focusNode.hasFocus) {
      _ctrl.text = '${widget.quantity}';
    } else if (widget.quantity != oldWidget.quantity && _focusNode.hasFocus) {
      final currentParsed = int.tryParse(_ctrl.text.trim());
      if (currentParsed != null && currentParsed > widget.quantity) {
        // Clamped by stock limit — reflect clamped value
        _ctrl.text = '${widget.quantity}';
        _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
      }
    }
  }

  void _handleFocusChange() {
    if (!_focusNode.hasFocus) {
      _commitOrRestore();
    }
  }

  void _commitOrRestore() {
    final parsed = int.tryParse(_ctrl.text.trim());
    if (parsed == null || parsed <= 0) {
      _ctrl.text = '${widget.quantity}';
      return;
    }
    if (parsed != widget.quantity) {
      widget.onSubmittedQty(parsed);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 36,
      height: 24,
      child: TextField(
        controller: _ctrl,
        focusNode: _focusNode,
        textAlign: TextAlign.center,
        textAlignVertical: TextAlignVertical.center,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: AppTypography.bodyMedium.copyWith(fontSize: 12.5),
        decoration: const InputDecoration(
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.symmetric(vertical: 5, horizontal: 2),
        ),
        onChanged: (val) {
          final parsed = int.tryParse(val.trim());
          if (parsed != null && parsed > 0) {
            widget.onSubmittedQty(parsed);
          }
        },
        onSubmitted: (_) => _commitOrRestore(),
      ),
    );
  }
}

/// Shared POS Receipts & Returns modal used from both POS top bar and Invoices (REC-*).
class PosReceiptsReturnModal {
  static Future<void> show(BuildContext context, {String? initialReceiptNumber}) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _PosReceiptsReturnDialog(initialReceiptNumber: initialReceiptNumber),
    );
  }
}

class _PosReceiptsReturnDialog extends StatefulWidget {
  final String? initialReceiptNumber;

  const _PosReceiptsReturnDialog({this.initialReceiptNumber});

  @override
  State<_PosReceiptsReturnDialog> createState() => _PosReceiptsReturnDialogState();
}

class _PosReceiptsReturnDialogState extends State<_PosReceiptsReturnDialog> {
  bool _loading = true;
  bool _didLoad = false;
  String _search = '';
  List<Map<String, dynamic>> _sales = [];
  Map<String, dynamic>? _selectedSale;

  final Map<String, double> _returnQtys = {};
  String _refundMethod = 'CASH';
  bool _restockItems = true;
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didLoad) {
      _didLoad = true;
      _loadSales();
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSales() async {
    setState(() => _loading = true);
    final store = ApexScope.of(context).apexStore;
    final rows = await store.fetchPosSales(limit: 50);
    if (!mounted) return;
    Map<String, dynamic>? autoPick;
    if (widget.initialReceiptNumber != null) {
      autoPick = rows.where((s) => s['receiptNumber']?.toString() == widget.initialReceiptNumber).firstOrNull;
    }
    setState(() {
      _sales = rows;
      _loading = false;
      if (autoPick != null) _selectSale(autoPick);
    });
  }

  String _receiptLabel(Map<String, dynamic> sale) {
    final raw = sale['receiptNumber'] ?? sale['saleNumber'];
    final s = raw?.toString().trim() ?? '';
    return s.isEmpty || s == 'null' ? 'POS Receipt' : s;
  }

  List<Map<String, dynamic>> _extractLines(Map<String, dynamic> sale) {
    final raw = (sale['lines'] as List?) ?? (sale['items'] as List?) ?? const [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  void _selectSale(Map<String, dynamic> sale) {
    _returnQtys.clear();
    for (final l in _extractLines(sale)) {
      final pid = l['productId']?.toString() ?? '';
      if (pid.isNotEmpty) {
        _returnQtys[pid] = 0.0;
      }
    }
    _refundMethod = 'CASH';
    _restockItems = true;
    _reasonCtrl.clear();
    _selectedSale = sale;
  }

  double get _estimatedRefundTotal {
    if (_selectedSale == null) return 0.0;
    double sum = 0.0;
    for (final l in _extractLines(_selectedSale!)) {
      final pid = l['productId']?.toString() ?? '';
      final qty = _returnQtys[pid] ?? 0.0;
      if (qty <= 0) continue;
      final unitPrice = double.tryParse(l['unitPrice']?.toString() ?? '0') ?? 0.0;
      final taxRate = double.tryParse(l['taxRate']?.toString() ?? '0.10') ?? 0.10;
      final sub = qty * unitPrice;
      sum += sub + (sub * taxRate);
    }
    return sum;
  }

  Future<void> _submitRefund() async {
    if (_selectedSale == null || _submitting) return;
    final items = _returnQtys.entries
        .where((e) => e.value > 0)
        .map((e) => {'productId': e.key, 'quantity': e.value})
        .toList();
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one item quantity to return.'), backgroundColor: AppColors.danger),
      );
      return;
    }

    setState(() => _submitting = true);
    final store = ApexScope.of(context).apexStore;
    final res = await store.refundPosSale(_selectedSale!['id'].toString(), {
      'items': items,
      'refundMethod': _refundMethod,
      'restockItems': _restockItems,
      if (_reasonCtrl.text.trim().isNotEmpty) 'reason': _reasonCtrl.text.trim(),
    });
    if (!mounted) return;
    setState(() => _submitting = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (res.success) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _sales.where((s) {
      if (_search.trim().isEmpty) return true;
      final q = _search.toLowerCase();
      final rec = _receiptLabel(s).toLowerCase();
      final cust = (s['customer'] is Map ? (s['customer']['name'] ?? '') : 'Walk-in').toString().toLowerCase();
      return rec.contains(q) || cust.contains(q);
    }).toList();

    return Dialog(
      child: SizedBox(
        width: 720,
        height: 580,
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
                      if (_selectedSale != null) ...[
                        IconButton(
                          icon: const Icon(Icons.arrow_back, size: 18),
                          onPressed: _submitting ? null : () => setState(() => _selectedSale = null),
                          tooltip: 'Back to receipts',
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        _selectedSale == null
                            ? 'POS Receipts & Returns'
                            : 'Return / Refund ${_receiptLabel(_selectedSale!)}',
                        style: AppTypography.sectionHeading,
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: _submitting ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Expanded(child: Center(child: CircularProgressIndicator()))
              else if (_selectedSale == null) ...[
                TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search receipt # (e.g. REC-2026-0001) or customer...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(child: Text('No POS receipts found.'))
                      : ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final sale = filtered[idx];
                            final status = (sale['status'] ?? 'COMPLETED').toString();
                            final total = double.tryParse((sale['total'] ?? 0).toString()) ?? 0.0;
                            final canRefund = status != 'REFUNDED' && status != 'VOIDED';
                            final custName = sale['customer'] is Map
                                ? (sale['customer']['name'] ?? 'Walk-in').toString()
                                : 'Walk-in Customer';
                            return ListTile(
                              dense: true,
                              title: Text(
                                '${_receiptLabel(sale)}  •  $custName',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text('Status: $status  •  Total: ${CurrencyFormatter.formatBHD(total)}'),
                              trailing: canRefund
                                  ? OutlinedButton.icon(
                                      onPressed: () => setState(() => _selectSale(sale)),
                                      icon: const Icon(Icons.assignment_return_outlined, size: 15),
                                      label: const Text('Return / Refund'),
                                    )
                                  : Chip(
                                      label: Text(status, style: const TextStyle(fontSize: 11)),
                                    ),
                            );
                          },
                        ),
                ),
              ] else ...[
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Select items & quantities to return:', style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        ..._extractLines(_selectedSale!).map((line) {
                          final pid = line['productId']?.toString() ?? '';
                          final prodName =
                              (line['product'] is Map ? line['product']['name'] : line['name'])?.toString() ?? 'Item';
                          final soldQty = double.tryParse((line['quantity'] ?? 0).toString()) ?? 0.0;
                          final unitPrice = double.tryParse((line['unitPrice'] ?? 0).toString()) ?? 0.0;
                          final curRet = _returnQtys[pid] ?? 0.0;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              border: Border.all(color: AppColors.border),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(prodName, style: const TextStyle(fontWeight: FontWeight.w600)),
                                      Text(
                                        'Sold: ${soldQty.toStringAsFixed(0)} × ${CurrencyFormatter.formatBHD(unitPrice)}',
                                        style: AppTypography.body.copyWith(fontSize: 12, color: AppColors.secondaryText),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline, size: 18),
                                  onPressed: curRet > 0
                                      ? () => setState(() => _returnQtys[pid] = (curRet - 1).clamp(0.0, soldQty))
                                      : null,
                                ),
                                SizedBox(
                                  width: 36,
                                  child: Text(
                                    curRet.toStringAsFixed(0),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline, size: 18),
                                  onPressed: curRet < soldQty
                                      ? () => setState(() => _returnQtys[pid] = (curRet + 1).clamp(0.0, soldQty))
                                      : null,
                                ),
                                TextButton(
                                  onPressed: () => setState(() => _returnQtys[pid] = soldQty),
                                  child: const Text('All'),
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: _refundMethod,
                                decoration: const InputDecoration(labelText: 'Refund Method', isDense: true),
                                items: const [
                                  DropdownMenuItem(value: 'CASH', child: Text('Cash (1010)')),
                                  DropdownMenuItem(value: 'CARD', child: Text('Card / Bank (1020)')),
                                  DropdownMenuItem(value: 'BENEFIT_PAY', child: Text('BenefitPay (1020)')),
                                  DropdownMenuItem(value: 'CREDIT', child: Text('Customer Tab / AR (1200)')),
                                ],
                                onChanged: (v) {
                                  if (v != null) setState(() => _refundMethod = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: _restockItems,
                                onChanged: (v) => setState(() => _restockItems = v ?? true),
                                title: const Text('Restock returned items', style: TextStyle(fontSize: 13)),
                                subtitle: Text(
                                  _restockItems
                                      ? 'Adds qty back to sellable stock'
                                      : 'Damaged: logs to 5020 Write-Off & Damage',
                                  style: AppTypography.body.copyWith(fontSize: 11, color: AppColors.secondaryText),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _reasonCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Return Reason (optional)',
                            hintText: 'e.g., Damaged packaging / customer changed mind',
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Refund Total (incl. VAT): ${CurrencyFormatter.formatBHD(_estimatedRefundTotal)}',
                      style: AppTypography.cardHeading.copyWith(color: AppColors.danger),
                    ),
                    Row(
                      children: [
                        OutlinedButton(
                          onPressed: _submitting ? null : () => setState(() => _selectedSale = null),
                          child: const Text('Back'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
                          onPressed: _submitting ? null : _submitRefund,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.assignment_return_outlined, size: 16),
                          label: Text(_submitting ? 'Processing...' : 'Confirm Refund'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
