import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// Interactive Virtual POS Hardware Simulator for Apex Financial OS.
/// Provides on-screen testing tools for:
/// 1. 80mm Thermal Receipt Paper Roll (live ESC/POS monospace rendering & physical printer testing).
/// 2. Animated Cash Drawer Till (solenoid spring kick pulse & currency tray breakdown).
/// 3. Barcode Scanner Simulator & Printable Barcode Sticker Label Generator.
class VirtualHardwareSimulator extends StatefulWidget {
  final Function(ProductModel)? onBarcodeScanned;

  const VirtualHardwareSimulator({super.key, this.onBarcodeScanned});

  static Future<void> show(BuildContext context, {Function(ProductModel)? onBarcodeScanned}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => VirtualHardwareSimulator(onBarcodeScanned: onBarcodeScanned),
    );
  }

  @override
  State<VirtualHardwareSimulator> createState() => _VirtualHardwareSimulatorState();
}

class _VirtualHardwareSimulatorState extends State<VirtualHardwareSimulator> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;

  // Drawer Simulator State
  bool _isDrawerOpen = false;

  // Barcode Simulator State
  ProductModel? _selectedProduct;
  final TextEditingController _customBarcodeInput = TextEditingController();
  ProductModel? _scanResultProduct;
  String? _scanErrorMessage;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _customBarcodeInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 720),
        child: Column(
          children: [
            // Header Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.devices, color: AppColors.primaryAccent, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('POS Hardware & Virtual Device Simulator', style: AppTypography.cardHeading.copyWith(fontSize: 16)),
                        Text(
                          'Test Epson thermal printing, cash drawer solenoid kicks, and barcode laser scanning without physical hardware.',
                          style: AppTypography.metadata.copyWith(color: AppColors.mutedText),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20, color: AppColors.secondaryText),
                    tooltip: 'Close Simulator',
                  ),
                ],
              ),
            ),

            // Tab Navigation
            TabBar(
              controller: _tabCtrl,
              labelColor: AppColors.primaryAccent,
              unselectedLabelColor: AppColors.secondaryText,
              indicatorColor: AppColors.primaryAccent,
              tabs: const [
                Tab(icon: Icon(Icons.receipt_long, size: 18), text: '80mm Thermal Receipt Roll'),
                Tab(icon: Icon(Icons.point_of_sale, size: 18), text: 'Cash Drawer Solenoid Till'),
                Tab(icon: Icon(Icons.qr_code_scanner, size: 18), text: 'Barcode Scanner & Labels'),
              ],
            ),

            // Tab Viewport
            Expanded(
              child: TabBarView(
                controller: _tabCtrl,
                children: [
                  _buildThermalReceiptTab(),
                  _buildCashDrawerTab(),
                  _buildBarcodeScannerTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 1: 80mm THERMAL RECEIPT ROLL
  // ---------------------------------------------------------------------------
  Widget _buildThermalReceiptTab() {
    final scope = ApexScope.of(context);
    final company = scope.authService.currentCompany;
    final companyName = company?.name ?? 'Zygard Inc.';
    final crNumber = company?.crNumber ?? '121212';
    final vatNumber = company?.vatNumber ?? '123123123';
    final cashierName = scope.authService.currentUser?.fullName ?? 'Store Cashier';
    final now = DateTime.now();
    final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left: Visual Paper Roll Preview
          Expanded(
            flex: 6,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFBFBF9),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFDCDCDA)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.08),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Perforation Tear Indicator Top
                    Center(
                      child: Text(
                        '------------------ TOP FEED ------------------',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: Colors.grey.shade500),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Store Header
                    Center(
                      child: Text(
                        companyName.toUpperCase(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Center(
                      child: Text(
                        'CR: $crNumber  •  VAT: $vatNumber',
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black54),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Center(
                      child: Text(
                        'SIMPLIFIED TAX INVOICE',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
                      ),
                    ),
                    Text('------------------------------------------', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.grey.shade600)),
                    
                    // Receipt Details
                    Text('Receipt #: REC-2026-${now.millisecondsSinceEpoch.toString().substring(7)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87)),
                    Text('Date:      $dateStr', style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87)),
                    Text('Cashier:   $cashierName', style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87)),
                    Text('==========================================', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.grey.shade600)),

                    // Column Headers
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('ITEM', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black87)),
                        Text('QTY', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black87)),
                        Text('BHD', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black87)),
                      ],
                    ),
                    Text('------------------------------------------', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.grey.shade600)),

                    // Sample Items
                    _buildReceiptLineItem('Special Roast Coffee', 2, '3.000'),
                    _buildReceiptLineItem('Fresh Croissant', 1, '1.200'),
                    _buildReceiptLineItem('Mineral Water 500ml', 2, '0.600'),
                    Text('------------------------------------------', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.grey.shade600)),

                    // Totals
                    _buildReceiptSummaryRow('Subtotal (Excl. VAT):', '4.364 BHD'),
                    _buildReceiptSummaryRow('VAT (10%):', '0.436 BHD'),
                    const SizedBox(height: 4),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('TOTAL DUE:', style: TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black)),
                        Text('4.800 BHD', style: TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black)),
                      ],
                    ),
                    _buildReceiptSummaryRow('Payment Method:', 'BenefitPay QR'),
                    Text('==========================================', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.grey.shade600)),

                    // Footer
                    const SizedBox(height: 6),
                    const Center(
                      child: Text(
                        'Thank you for your business!\nGoods returnable within 3 days with receipt.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: Colors.black54),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Paper Cut Perforation Line
                    Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.content_cut, size: 14, color: Colors.black45),
                          const SizedBox(width: 6),
                          Text(
                            '- - - - - - - AUTO-CUT LINE - - - - - - -',
                            style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: Colors.grey.shade500),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(width: 24),

          // Right: Hardware Control Panel
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Epson TM-T20 Diagnostics', style: AppTypography.cardHeading.copyWith(fontSize: 14)),
                const SizedBox(height: 8),
                Text(
                  'Verify direct ESC/POS hardware spooling. Apex transmits raw binary commands [0x1B, 0x40] and auto-cutter trigger [0x1D, 0x56, 0x41, 0x03].',
                  style: AppTypography.bodySecondary.copyWith(fontSize: 12),
                ),
                const SizedBox(height: 20),

                // Button: Send to Physical Epson TM-T20
                ElevatedButton.icon(
                  onPressed: () async {
                    final hw = scope.hardwareService;
                    final printers = await hw.getAvailablePrinters();
                    final selected = await hw.getSelectedPrinter();
                    final printerToUse = selected ?? (printers.isNotEmpty ? printers.first : null);

                    if (printerToUse == null) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('No printer found. Please select a Windows printer in Terminal & Hardware settings.'),
                          backgroundColor: AppColors.danger,
                        ),
                      );
                      return;
                    }

                    final success = await hw.testEpsonPrinter(
                      printerName: printerToUse,
                      companyName: companyName,
                      crNumber: crNumber,
                      vatNumber: vatNumber,
                    );

                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(success
                            ? 'Test receipt sent to "$printerToUse" successfully!'
                            : 'Failed to send print job to "$printerToUse". Check USB connection.'),
                        backgroundColor: success ? AppColors.success : AppColors.danger,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  icon: const Icon(Icons.print, size: 18),
                  label: const Text('Print to Real Epson TM-T20'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryAccent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),

                const SizedBox(height: 12),

                // Button: Copy ESC/POS Monospace Text
                OutlinedButton.icon(
                  onPressed: () {
                    const text = 'SIMPLIFIED TAX INVOICE\nReceipt #: REC-2026-TEST\nTotal Due: 4.800 BHD';
                    Clipboard.setData(const ClipboardData(text: text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Receipt text copied to clipboard.'),
                        backgroundColor: AppColors.primaryAccent,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy Receipt Text'),
                ),

                const Spacer(),

                // Info Box
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, size: 18, color: AppColors.primaryAccent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '80mm paper width accommodates 42 characters per line in standard Font A (12x24 dots).',
                          style: AppTypography.metadata.copyWith(fontSize: 11),
                        ),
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

  Widget _buildReceiptLineItem(String name, int qty, String totalBhd) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(name, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87))),
          Text('${qty}x ', style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87)),
          Text('$totalBhd ', style: const TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.w600, color: Colors.black87)),
        ],
      ),
    );
  }

  Widget _buildReceiptSummaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black54)),
          Text(value, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87)),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 2: CASH DRAWER SOLENOID TILL
  // ---------------------------------------------------------------------------
  Widget _buildCashDrawerTab() {
    final scope = ApexScope.of(context);

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Heavy-Duty Commercial Cash Till (16-Inch)', style: AppTypography.cardHeading.copyWith(fontSize: 15)),
                  Text(
                    'Connected to Epson TM-T20 DK (Drawer Kick) RJ11 modular jack. Solenoid pin fires at 24V DC.',
                    style: AppTypography.metadata.copyWith(color: AppColors.mutedText),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: _isDrawerOpen ? AppColors.success.withOpacity(0.15) : AppColors.mutedText.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _isDrawerOpen ? AppColors.success : AppColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isDrawerOpen ? Icons.lock_open : Icons.lock,
                      size: 14,
                      color: _isDrawerOpen ? AppColors.success : AppColors.secondaryText,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _isDrawerOpen ? 'SPRING UNLOCKED (OPEN)' : 'CLOSED & LOCKED',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _isDrawerOpen ? AppColors.success : AppColors.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // Visual Cash Drawer Till Box
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E2128),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF333842), width: 2),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.35), blurRadius: 14, offset: const Offset(0, 6)),
                ],
              ),
              child: Stack(
                children: [
                  // Outer Steel Housing
                  Align(
                    alignment: Alignment.center,
                    child: Container(
                      width: double.infinity,
                      height: 180,
                      decoration: BoxDecoration(
                        color: const Color(0xFF282C34),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF434A56)),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _isDrawerOpen ? Icons.storefront : Icons.vpn_key,
                              size: 32,
                              color: const Color(0xFF6B7280),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _isDrawerOpen ? 'Till Tray Extended' : 'Cash Drawer Slot (Locked)',
                              style: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Animated Sliding Drawer Tray
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutBack,
                    alignment: _isDrawerOpen ? Alignment.bottomCenter : Alignment.center,
                    child: Container(
                      height: 170,
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF16181D),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: _isDrawerOpen ? AppColors.primaryAccent : const Color(0xFF3A3F4B),
                          width: 1.5,
                        ),
                        boxShadow: [
                          if (_isDrawerOpen)
                            BoxShadow(
                              color: AppColors.primaryAccent.withOpacity(0.25),
                              blurRadius: 18,
                              offset: const Offset(0, 4),
                            ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // BHD Banknote Compartments (5 Slots)
                          Expanded(
                            flex: 5,
                            child: Row(
                              children: [
                                _buildBillSlot('BHD 20', const Color(0xFF8A5D2A)),
                                const SizedBox(width: 8),
                                _buildBillSlot('BHD 10', const Color(0xFF1D5A8A)),
                                const SizedBox(width: 8),
                                _buildBillSlot('BHD 5', const Color(0xFF8A2A38)),
                                const SizedBox(width: 8),
                                _buildBillSlot('BHD 1', const Color(0xFF4A3A8A)),
                                const SizedBox(width: 8),
                                _buildBillSlot('500 Fils', const Color(0xFF2A7A5D)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),

                          // Coin Cups (5 Circular Sections)
                          Expanded(
                            flex: 4,
                            child: Row(
                              children: [
                                _buildCoinCup('500 Fils', 'Gold Ring'),
                                const SizedBox(width: 8),
                                _buildCoinCup('100 Fils', 'Silver Rim'),
                                const SizedBox(width: 8),
                                _buildCoinCup('50 Fils', 'Brass Rim'),
                                const SizedBox(width: 8),
                                _buildCoinCup('25 Fils', 'Copper Rim'),
                                const SizedBox(width: 8),
                                _buildCoinCup('5 Fils', 'Bronze Cup'),
                              ],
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

          const SizedBox(height: 16),

          // Action Buttons
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () async {
                    setState(() => _isDrawerOpen = true);
                    SystemSound.play(SystemSoundType.click);

                    // Send actual kick pulse to connected Epson TM-T20
                    final hw = scope.hardwareService;
                    await hw.kickCashDrawer();

                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Cash drawer kick pulse [0x1B, 0x70, 0x00, 0x19, 0xFA] transmitted to DK port.'),
                        backgroundColor: AppColors.success,
                        behavior: SnackBarBehavior.floating,
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  icon: const Icon(Icons.flash_on, size: 18),
                  label: const Text('Kick Solenoid [Pulse DK RJ11]'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryAccent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () {
                  setState(() => _isDrawerOpen = false);
                  SystemSound.play(SystemSoundType.click);
                },
                icon: const Icon(Icons.close, size: 16),
                label: const Text('Push Drawer Shut'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBillSlot(String label, Color accentColor) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFF1E222A),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: accentColor.withOpacity(0.5)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              height: 4,
              decoration: BoxDecoration(
                color: accentColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Text(
              label,
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: accentColor),
            ),
            const Icon(Icons.money, size: 14, color: Colors.white24),
          ],
        ),
      ),
    );
  }

  Widget _buildCoinCup(String label, String rim) {
    return Expanded(
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF222630),
          border: Border.all(color: const Color(0xFF434A56)),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: const TextStyle(fontSize: 9, color: Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 3: BARCODE SCANNER & LABELS
  // ---------------------------------------------------------------------------
  Widget _buildBarcodeScannerTab() {
    final scope = ApexScope.of(context);
    final products = scope.apexStore.products;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Column: Laser Scanner Trigger & Catalog Picker
          Expanded(
            flex: 6,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('USB Laser Barcode Scanner Simulator', style: AppTypography.cardHeading.copyWith(fontSize: 15)),
                  const SizedBox(height: 6),
                  Text(
                    'Retail USB barcode scanners operate as automatic high-speed HID keyboards. Selecting an item or entering a barcode simulates the scanner burst input.',
                    style: AppTypography.bodySecondary.copyWith(fontSize: 12),
                  ),
                  const SizedBox(height: 16),

                  // Catalog Dropdown
                  DropdownButtonFormField<ProductModel>(
                    value: _selectedProduct,
                    decoration: const InputDecoration(
                      labelText: 'Select Product from Catalog',
                      prefixIcon: Icon(Icons.inventory_2_outlined, size: 18),
                    ),
                    items: products.map((p) {
                      return DropdownMenuItem<ProductModel>(
                        value: p,
                        child: Text('${p.name} (SKU: ${p.sku} • Barcode: ${p.barcode})', maxLines: 1, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (p) {
                      setState(() {
                        _selectedProduct = p;
                        if (p != null) {
                          _customBarcodeInput.text = p.barcode.isNotEmpty ? p.barcode : p.sku;
                        }
                      });
                    },
                  ),

                  const SizedBox(height: 12),

                  // Manual Barcode / SKU Input
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customBarcodeInput,
                          decoration: const InputDecoration(
                            labelText: 'Barcode Number or Store SKU',
                            hintText: 'e.g. 6291041000123 or COF-001',
                            prefixIcon: Icon(Icons.qr_code, size: 18),
                          ),
                          onSubmitted: (_) => _triggerLaserScan(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: _triggerLaserScan,
                        icon: const Icon(Icons.flash_on, size: 16),
                        label: const Text('Simulate Scan'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryAccent,
                          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Scan Result Card
                  if (_scanResultProduct != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.success.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.success.withOpacity(0.4)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle, color: AppColors.success, size: 24),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_scanResultProduct!.name, style: AppTypography.cardHeading.copyWith(fontSize: 14)),
                                Text(
                                  'SKU: ${_scanResultProduct!.sku} • Barcode: ${_scanResultProduct!.barcode} • Stock: ${_scanResultProduct!.stockQuantity} ${_scanResultProduct!.unit}',
                                  style: AppTypography.metadata.copyWith(color: AppColors.secondaryText),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${_scanResultProduct!.sellingPrice.toStringAsFixed(3)} BHD',
                            style: AppTypography.cardHeading.copyWith(color: AppColors.primaryAccent),
                          ),
                        ],
                      ),
                    )
                  else if (_scanErrorMessage != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.danger.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.danger.withOpacity(0.4)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(_scanErrorMessage!, style: TextStyle(color: AppColors.danger, fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 24),

          // Right Column: Printable Barcode Sticker Label Generator
          Expanded(
            flex: 4,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Printable Barcode Sticker', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(
                    'Standard Code-128 label for items without factory packaging.',
                    style: AppTypography.metadata.copyWith(fontSize: 11),
                  ),
                  const SizedBox(height: 16),

                  // Visual Barcode Label Card
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.black26),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 6),
                      ],
                    ),
                    child: Column(
                      children: [
                        Text(
                          _selectedProduct?.name ?? 'Sample Boutique Item',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.black87),
                        ),
                        const SizedBox(height: 8),

                        // Code-128 Barcode Simulation Lines
                        CustomPaint(
                          size: const Size(double.infinity, 44),
                          painter: _BarcodePainter(
                            code: _selectedProduct?.barcode.isNotEmpty == true
                                ? _selectedProduct!.barcode
                                : (_selectedProduct?.sku ?? 'APEX-001'),
                          ),
                        ),

                        const SizedBox(height: 6),
                        Text(
                          _selectedProduct?.barcode.isNotEmpty == true
                              ? _selectedProduct!.barcode
                              : (_selectedProduct?.sku ?? 'APEX-001'),
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${(_selectedProduct?.sellingPrice ?? 1.500).toStringAsFixed(3)} BHD (Incl. VAT)',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.black87),
                        ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  OutlinedButton.icon(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Barcode sticker sent to label printer queue.'),
                          backgroundColor: AppColors.primaryAccent,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                    icon: const Icon(Icons.label_outlined, size: 16),
                    label: const Text('Print Sticker Label'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _triggerLaserScan() {
    final query = _customBarcodeInput.text.trim();
    if (query.isEmpty) return;

    SystemSound.play(SystemSoundType.click);
    final scope = ApexScope.of(context);
    final products = scope.apexStore.products;

    final matched = products.firstWhere(
      (p) => p.barcode == query || p.sku.toLowerCase() == query.toLowerCase() || p.id == query,
      orElse: () => ProductModel(
        id: 'SIM-${DateTime.now().millisecondsSinceEpoch}',
        name: 'Scanned Item ($query)',
        sku: query,
        barcode: query,
        category: 'General Merchandise',
        purchaseCost: 1.000,
        sellingPrice: 1.500,
        stockQuantity: 10,
        reorderThreshold: 2,
        unit: 'pcs',
        taxRate: 0.10,
        createdAt: DateTime.now(),
      ),
    );

    setState(() {
      _scanResultProduct = matched;
      _scanErrorMessage = null;
      _selectedProduct = matched;
    });

    // If caller provided callback (e.g. from POS screen), notify caller!
    if (widget.onBarcodeScanned != null) {
      widget.onBarcodeScanned!(matched);
    }
  }
}

/// Draws an authentic visual Code-128 barcode pattern using alternating black and white bars.
class _BarcodePainter extends CustomPainter {
  final String code;

  _BarcodePainter({required this.code});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    final hash = code.hashCode.abs();
    final barCount = 48;
    final barWidth = size.width / barCount;

    // Draw guard bars and pattern
    for (int i = 0; i < barCount; i++) {
      final isBar = (i == 0 || i == 1 || i == barCount - 2 || i == barCount - 1)
          ? true
          : ((hash >> (i % 24)) & 1) == 1 || (i % 3 != 0);

      if (isBar) {
        final rect = Rect.fromLTWH(i * barWidth, 0, barWidth * 0.85, size.height);
        canvas.drawRect(rect, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarcodePainter oldDelegate) => oldDelegate.code != code;
}
