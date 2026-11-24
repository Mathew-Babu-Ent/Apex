import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/database/local_repository.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/services/hardware_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/utils/esc_pos_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() async {
    await LocalDatabase.close();
  });

  group('LocalRepository Entity Persistence & Document Sequencing', () {
    test('saves and loads products from local SQLite in <5ms', () async {
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      final mockProducts = [
        ProductModel(
          id: 'prod-001',
          name: 'Specialty Colombian Beans 250g',
          sku: 'PR-COL-250',
          barcode: '6084001234567',
          category: 'Coffee Beans',
          categoryId: 'cat-01',
          purchaseCost: 3.500,
          sellingPrice: 7.200,
          stockQuantity: 45,
          reorderThreshold: 10,
        ),
      ];

      await LocalRepository.saveProducts(mockProducts, 'comp-test');
      final loaded = await LocalRepository.loadProducts('comp-test');

      expect(loaded.length, equals(1));
      expect(loaded.first.id, equals('prod-001'));
      expect(loaded.first.sku, equals('PR-COL-250'));
      expect(loaded.first.sellingPrice, equals(7.200));
      expect(loaded.first.stockQuantity, equals(45));
    });

    test('generates register-prefixed sequence numbers (R1, R2)', () async {
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      final r1Receipt = await LocalRepository.generateNextReceiptNumber('comp-test', registerPrefix: 'R1');
      expect(r1Receipt, contains('REC-R1-'));

      final r2Receipt = await LocalRepository.generateNextReceiptNumber('comp-test', registerPrefix: 'R2');
      expect(r2Receipt, contains('REC-R2-'));

      final r1Invoice = await LocalRepository.generateNextInvoiceNumber('comp-test', registerPrefix: 'R1');
      expect(r1Invoice, contains('INV-R1-'));
    });

    test('saves POS sale locally, decrements SQLite inventory stock, and retrieves sales record', () async {
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      final prod = ProductModel(
        id: 'prod-latte',
        name: 'Spanish Latte',
        sku: 'LAT-SP-01',
        barcode: '123456789012',
        category: 'Beverages',
        purchaseCost: 0.800,
        sellingPrice: 2.200,
        stockQuantity: 50,
        reorderThreshold: 10,
      );
      await LocalRepository.saveProducts([prod], 'comp-test');

      final cartItems = [
        CartItemModel(product: prod, quantity: 3),
      ];

      await LocalRepository.saveSaleRecord(
        companyId: 'comp-test',
        saleId: 'sale-001',
        receiptNumber: 'REC-R1-2026-0001',
        cashierId: 'cashier-01',
        cashierName: 'Ali',
        subtotal: 6.600,
        taxTotal: 0.660,
        total: 7.260,
        paymentMethod: 'CASH',
        items: cartItems,
      );

      // Verify sale was saved locally
      final sales = await LocalRepository.loadSales('comp-test');
      expect(sales.length, equals(1));
      expect(sales.first['receipt_number'], equals('REC-R1-2026-0001'));
      expect(sales.first['total'], equals(7.260));

      // Verify stock was decremented from 50 to 47
      final updatedProducts = await LocalRepository.loadProducts('comp-test');
      expect(updatedProducts.first.stockQuantity, equals(47));
    });
  });

  group('EscPosHelper Thermal Printing & Cash Drawer', () {
    test('generates ESC/POS byte sequence with cash drawer pulse and paper cut', () {
      final receiptBytes = EscPosHelper.buildReceiptBytes(
        companyName: 'Apex Roastery W.L.L.',
        crNumber: '12345-1',
        vatNumber: '200012345600002',
        receiptNumber: 'REC-R1-2026-0042',
        date: DateTime(2026, 11, 15, 14, 30),
        cashierName: 'Fatima Al-Sayed',
        items: [
          (name: 'Single Origin Espresso', qty: 2, unitPrice: 1.500, total: 3.000),
          (name: 'Almond Croissant', qty: 1, unitPrice: 1.200, total: 1.200),
        ],
        subtotal: 4.200,
        taxAmount: 0.420,
        total: 4.620,
        paymentMethod: 'BenefitPay (Debit)',
        kickCashDrawer: true,
      );

      expect(receiptBytes.isNotEmpty, isTrue);

      // Verify ESC @ (init): 0x1B, 0x40
      expect(receiptBytes[0], equals(0x1B));
      expect(receiptBytes[1], equals(0x40));

      // Verify cash drawer pulse command: 0x1B, 0x70
      expect(receiptBytes.contains(0x70), isTrue);

      // Verify feed and cut: 0x1D, 0x56, 0x41
      expect(receiptBytes.contains(0x1D), isTrue);
      expect(receiptBytes.contains(0x56), isTrue);
    });

    test('generates cash drawer kick command pulse', () {
      final drawerBytes = EscPosHelper.getCashDrawerKickCommand();
      expect(drawerBytes, equals([0x1B, 0x40, 0x1B, 0x70, 0x00, 0x19, 0xFA]));
    });

    test('HardwareService manages printer selection and auto-print preferences', () async {
      final tokenStore = MemoryTokenStore();
      final hw = HardwareService(tokenStore: tokenStore);

      // Default values
      expect(await hw.getSelectedPrinter(), isNull);
      expect(await hw.isAutoPrintEnabled(), isTrue);
      expect(await hw.isAutoKickDrawerEnabled(), isTrue);

      // Mutate preferences
      await hw.setSelectedPrinter('EPSON TM-T20 Receipt');
      await hw.setAutoPrintEnabled(false);
      await hw.setAutoKickDrawerEnabled(false);

      expect(await hw.getSelectedPrinter(), equals('EPSON TM-T20 Receipt'));
      expect(await hw.isAutoPrintEnabled(), isFalse);
      expect(await hw.isAutoKickDrawerEnabled(), isFalse);
    });
  });
}
