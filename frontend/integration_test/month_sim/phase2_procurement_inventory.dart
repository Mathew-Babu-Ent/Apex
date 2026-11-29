import 'package:flutter_test/flutter_test.dart';
import 'sim_context.dart';

/// Phase 2 (Days 2–8): Product categories, full 20-SKU roastery/bistro catalog,
/// barcode scanning lookup, suppliers, PO -> Bill conversion, direct purchase bills,
/// stock receipts, stock adjustments & movement edits, Vendor Credits (apply/refund/void),
/// and Payment Vouchers.
Future<void> runPhase2ProcurementInventory(MonthSimContext ctx) async {
  // 1. Product Categories
  for (final catName in ['Espresso Drinks', 'Specialty Coffee', 'Bakery & Pastry', 'Merchandise']) {
    final res = await ctx.postJson('/api/v1/inventory/categories', {'name': catName});
    ctx.categoryIds.add((res['category'] as Map)['id'] as String);
  }
  final catList = await ctx.getJson('/api/v1/inventory/categories');
  expect((catList['categories'] as List).length, greaterThanOrEqualTo(4));

  // 2. Suppliers (create + patch + fetch single)
  final supSpecs = [
    {'name': 'Ethiopian Highland Roasters', 'contactPerson': 'Yonas Bekele', 'phone': '+97339110001'},
    {'name': 'Manama Artisan Bakery', 'contactPerson': 'Noora Al-Mannai', 'phone': '+97339110002'},
    {'name': 'Gulf Packaging Supplies Co.', 'contactPerson': 'Sami Haddad', 'phone': '+97339110003'},
  ];
  for (final s in supSpecs) {
    final created = await ctx.postJson('/api/v1/suppliers', s);
    final id = (created['supplier'] as Map)['id'] as String;
    ctx.supplierIds.add(id);
  }
  final primarySupplierId = ctx.supplierIds.first;
  final secondSupplierId = ctx.supplierIds[1];
  await ctx.patchJson('/api/v1/suppliers/$secondSupplierId', {'contactPerson': 'Noora A. (Updated)'});
  await ctx.getJson('/api/v1/suppliers/$secondSupplierId');

  // 3. Create 20 catalog SKUs (drinks, beans, pastries, gear, including 1 low-stock item!)
  final catalog = [
    {'name': 'Signature Spanish Latte', 'sku': 'RB-101', 'barcode': '62910000101', 'cost': 0.850, 'price': 2.600, 'qty': 80, 'reorder': 10, 'tax': 0.10},
    {'name': 'V60 Single Origin Pour Over', 'sku': 'RB-102', 'barcode': '62910000102', 'cost': 1.100, 'price': 3.200, 'qty': 65, 'reorder': 10, 'tax': 0.10},
    {'name': 'Iced Cortado Oat Milk', 'sku': 'RB-103', 'barcode': '62910000103', 'cost': 0.900, 'price': 2.500, 'qty': 70, 'reorder': 10, 'tax': 0.10},
    {'name': 'Matcha Ceremonial Cloud', 'sku': 'RB-104', 'barcode': '62910000104', 'cost': 1.250, 'price': 3.400, 'qty': 50, 'reorder': 8, 'tax': 0.10},
    {'name': 'Cold Brew Concentrate 1L', 'sku': 'RB-105', 'barcode': '62910000105', 'cost': 2.200, 'price': 5.800, 'qty': 35, 'reorder': 6, 'tax': 0.10},
    {'name': 'Yirgacheffe Whole Beans 250g', 'sku': 'RB-201', 'barcode': '62910000201', 'cost': 2.800, 'price': 6.500, 'qty': 45, 'reorder': 8, 'tax': 0.10},
    {'name': 'Colombia Huila Roast 1kg', 'sku': 'RB-202', 'barcode': '62910000202', 'cost': 7.500, 'price': 16.000, 'qty': 30, 'reorder': 5, 'tax': 0.10},
    {'name': 'Brazil Santos Espresso 1kg', 'sku': 'RB-203', 'barcode': '62910000203', 'cost': 6.800, 'price': 14.500, 'qty': 40, 'reorder': 6, 'tax': 0.10},
    {'name': 'Decaf Sugarcane EA 250g', 'sku': 'RB-204', 'barcode': '62910000204', 'cost': 3.100, 'price': 6.900, 'qty': 25, 'reorder': 5, 'tax': 0.00},
    {'name': 'Artisan Butter Croissant', 'sku': 'RB-301', 'barcode': '62910000301', 'cost': 0.450, 'price': 1.500, 'qty': 90, 'reorder': 15, 'tax': 0.10},
    {'name': 'Pistachio Rose Danish', 'sku': 'RB-302', 'barcode': '62910000302', 'cost': 0.700, 'price': 2.200, 'qty': 60, 'reorder': 10, 'tax': 0.10},
    {'name': 'Salted Tahini Cookie', 'sku': 'RB-303', 'barcode': '62910000303', 'cost': 0.400, 'price': 1.400, 'qty': 75, 'reorder': 12, 'tax': 0.10},
    {'name': 'San Sebastian Cheesecake Slice', 'sku': 'RB-304', 'barcode': '62910000304', 'cost': 1.200, 'price': 3.500, 'qty': 40, 'reorder': 8, 'tax': 0.10},
    {'name': 'Turkey Pesto Brioche', 'sku': 'RB-305', 'barcode': '62910000305', 'cost': 1.150, 'price': 3.200, 'qty': 45, 'reorder': 8, 'tax': 0.10},
    {'name': 'V60 Ceramic Dripper 02', 'sku': 'RB-401', 'barcode': '62910000401', 'cost': 4.500, 'price': 11.000, 'qty': 18, 'reorder': 4, 'tax': 0.10},
    {'name': 'Digital Brew Scale 0.1g', 'sku': 'RB-402', 'barcode': '62910000402', 'cost': 8.000, 'price': 19.500, 'qty': 12, 'reorder': 3, 'tax': 0.10},
    {'name': 'Insulated Travel Tumbler', 'sku': 'RB-403', 'barcode': '62910000403', 'cost': 3.600, 'price': 9.000, 'qty': 24, 'reorder': 5, 'tax': 0.10},
    {'name': 'Hario Paper Filters (100pk)', 'sku': 'RB-404', 'barcode': '62910000404', 'cost': 1.200, 'price': 3.200, 'qty': 50, 'reorder': 10, 'tax': 0.10},
    {'name': 'Saffron Honey Bottle 250g', 'sku': 'RB-405', 'barcode': '62910000405', 'cost': 2.500, 'price': 5.900, 'qty': 3, 'reorder': 10, 'tax': 0.00}, // Intentionally low stock!
    {'name': 'Custom Roastery Tote Bag', 'sku': 'RB-406', 'barcode': '62910000406', 'cost': 1.800, 'price': 4.800, 'qty': 28, 'reorder': 6, 'tax': 0.10},
  ];

  for (int i = 0; i < catalog.length; i++) {
    final item = catalog[i];
    final res = await ctx.postJson('/api/v1/products', {
      'name': item['name'],
      'sku': item['sku'],
      'barcode': item['barcode'],
      'categoryId': ctx.categoryIds[i < 5 ? 0 : i < 9 ? 1 : i < 14 ? 2 : 3],
      'unit': 'pcs',
      'purchaseCost': item['cost'],
      'sellingPrice': item['price'],
      'initialStock': item['qty'],
      'reorderThreshold': item['reorder'],
      'taxRate': item['tax'],
      'supplierId': primarySupplierId,
      'paymentMethod': i % 2 == 0 ? 'BANK' : 'CASH',
      'note': 'Week-1 opening stock purchase',
    });
    final prod = res['product'] as Map<String, dynamic>;
    ctx.productIds.add(prod['id'] as String);
    ctx.productsBySku[item['sku'] as String] = prod;
  }

  // Barcode scan & product patch
  final scanned = await ctx.getJson('/api/v1/products/barcode/62910000101');
  expect((scanned['product'] as Map)['sku'], equals('RB-101'));
  final spanishLatteId = ctx.productsBySku['RB-101']!['id'] as String;
  await ctx.patchJson('/api/v1/products/$spanishLatteId', {'sellingPrice': 2.700});

  // Low-stock report must flag RB-405 (qty 3 <= reorder 10)
  final lowStock = await ctx.getJson('/api/v1/inventory/low-stock');
  expect(
    (lowStock['items'] as List).any((p) => (p as Map)['sku'] == 'RB-405'),
    isTrue,
  );

  // 4. Stock Purchase Receipt, Unified Stock Log, Adjustments (MANUAL & DAMAGE_LOSS), & Movement Audit/Patch
  final beansId = ctx.productsBySku['RB-201']!['id'] as String;
  await ctx.postJson('/api/v1/inventory/purchase-receipt', {
    'productId': beansId,
    'quantityReceived': 15,
    'unitCost': 2.800,
    'supplierId': primarySupplierId,
    'referenceId': 'GRN-W1-001',
    'paymentMethod': 'BANK',
    'note': 'Mid-week beans restock',
  });

  await ctx.postJson('/api/v1/inventory/stock-log', {
    'mode': 'EXISTING_PRODUCT',
    'productId': spanishLatteId,
    'movementType': 'PURCHASE_RECEIPT',
    'quantity': 10,
    'unitCost': 0.850,
    'supplierId': primarySupplierId,
    'paymentMethod': 'CASH',
    'referenceId': 'SLOG-001',
    'note': 'Direct cash top-up',
  });

  await ctx.postJson('/api/v1/inventory/adjust', {
    'productId': beansId,
    'newQuantity': 58,
    'reason': 'DAMAGE_LOSS',
    'referenceId': 'DMG-W1-01',
    'note': '2 bags punctured during unboxing',
  });

  final movList = await ctx.getJson('/api/v1/inventory/movements?limit=10');
  final movements = List<Map<String, dynamic>>.from(movList['movements'] as List);
  expect(movements, isNotEmpty);
  final firstMovId = movements.first['id'] as String;
  await ctx.getJson('/api/v1/inventory/movements/$firstMovId/receipt');

  // Patch & Delete a disposable manual adjustment movement
  final tempAdj = await ctx.postJson('/api/v1/inventory/adjust', {
    'productId': spanishLatteId,
    'newQuantity': 89,
    'reason': 'MANUAL_ADJUSTMENT',
    'note': 'Temp count check',
  });
  final tempMovId = (tempAdj['movement'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/inventory/movements/$tempMovId', {
    'note': 'Corrected temp count',
    'reasonNote': 'Audit correction note',
  });
  await ctx.deleteJson('/api/v1/inventory/movements/$tempMovId');

  // 5. Purchase Orders -> Edit -> Issue -> Convert to Purchase Bill + Direct Bills
  final poRes = await ctx.postJson('/api/v1/purchase-orders', {
    'supplierId': secondSupplierId,
    'status': 'DRAFT',
    'notes': 'Weekly bakery & beans replenishment',
    'items': [
      {
        'productId': ctx.productsBySku['RB-301']!['id'],
        'description': 'Artisan Butter Croissant',
        'quantity': 40,
        'unitCost': 0.450,
        'taxRate': 0.10,
      },
    ],
  });
  final poId = (poRes['purchaseOrder'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/purchase-orders/$poId', {
    'notes': 'Updated PO quantity for weekend rush',
    'items': [
      {
        'productId': ctx.productsBySku['RB-301']!['id'],
        'description': 'Artisan Butter Croissant',
        'quantity': 50,
        'unitCost': 0.450,
        'taxRate': 0.10,
      },
    ],
  });
  await ctx.patchJson('/api/v1/purchase-orders/$poId/status', {'status': 'ISSUED'});
  final convRes = await ctx.postJson('/api/v1/purchase-orders/$poId/convert', {
    'paymentSource': 'CREDIT',
    'updateStock': true,
    'notes': 'Converted from PO to AP Bill',
  });
  final convertedBillId = (convRes['bill'] as Map)['id'] as String;
  ctx.billIds.add(convertedBillId);

  // Additional direct Credit Purchase Bill for Vendor Credit & Payment Voucher testing
  final billRes = await ctx.postJson('/api/v1/purchases', {
    'supplierId': ctx.supplierIds.last,
    'billDate': MonthSimContext.isoDaysAgo(22),
    'dueDate': MonthSimContext.isoDaysAgo(8),
    'paymentSource': 'CREDIT',
    'notes': 'Bulk coffee cups & filters purchase',
    'items': [
      {
        'productId': ctx.productsBySku['RB-404']!['id'],
        'description': 'Hario Paper Filters (100pk)',
        'quantity': 30,
        'unitCost': 1.200,
        'taxRate': 0.10,
      },
    ],
  });
  final packagingBillId = (billRes['bill'] as Map)['id'] as String;
  ctx.billIds.add(packagingBillId);
  await ctx.getJson('/api/v1/purchases/$packagingBillId');

  // 6. Vendor Credits (apply + refund + void) & Bill Payments & Payment Vouchers
  final vcApplyRes = await ctx.postJson('/api/v1/vendor-credits', {
    'supplierId': secondSupplierId,
    'reason': 'Returned stale pastries credit',
    'reduceStock': true,
    'applyToBill': false,
    'items': [
      {
        'productId': ctx.productsBySku['RB-301']!['id'],
        'description': 'Artisan Butter Croissant',
        'quantity': 5,
        'unitCost': 0.450,
        'taxRate': 0.10,
      },
    ],
  });
  final vcApplyId = (vcApplyRes['vendorCredit'] as Map)['id'] as String;
  await ctx.postJson('/api/v1/vendor-credits/$vcApplyId/apply', {
    'billId': convertedBillId,
    'amount': 2.475,
  });

  final vcRefundRes = await ctx.postJson('/api/v1/vendor-credits', {
    'supplierId': primarySupplierId,
    'reason': 'Supplier rebate cashback',
    'reduceStock': false,
    'applyToBill': false,
    'items': [
      {'description': 'Volume Roast Rebate', 'quantity': 1, 'unitCost': 10.000, 'taxRate': 0.00},
    ],
  });
  final vcRefundId = (vcRefundRes['vendorCredit'] as Map)['id'] as String;
  await ctx.postJson('/api/v1/vendor-credits/$vcRefundId/refund', {
    'amount': 10.000,
    'paymentSource': 'BANK',
    'notes': 'Supplier wire rebate received',
  });

  final vcVoidRes = await ctx.postJson('/api/v1/vendor-credits', {
    'supplierId': primarySupplierId,
    'reason': 'Duplicate credit note draft',
    'reduceStock': false,
    'applyToBill': false,
    'items': [
      {'description': 'Mistaken Credit', 'quantity': 1, 'unitCost': 4.000, 'taxRate': 0.00},
    ],
  });
  await ctx.postJson('/api/v1/vendor-credits/${(vcVoidRes['vendorCredit'] as Map)['id']}/void', {
    'reason': 'Entered twice by mistake',
  });

  // Partial payment on convertedBillId via /purchases/:id/pay (SPLIT: Cash + Bank!)
  await ctx.postJson('/api/v1/purchases/$convertedBillId/pay', {
    'amount': 10.000,
    'paymentSource': 'SPLIT',
    'cashAmount': 4.000,
    'bankAmount': 6.000,
    'notes': 'Partial split bill settlement',
  });

  // Official Payment Voucher for packagingBillId + void a disposable voucher
  final pvRes = await ctx.postJson('/api/v1/vouchers/payment', {
    'supplierId': ctx.supplierIds.last,
    'billId': packagingBillId,
    'paymentMethod': 'BANK',
    'amount': 39.600,
    'reference': 'WT-W1-7712',
    'notes': 'Full bank wire settlement for packaging bill',
  });
  final pvId = (pvRes['paymentVoucher'] as Map)['id'] as String;
  await ctx.getJson('/api/v1/vouchers/payment/$pvId');

  final tempPv = await ctx.postJson('/api/v1/vouchers/payment', {
    'supplierId': secondSupplierId,
    'paymentMethod': 'CASH',
    'amount': 5.000,
    'notes': 'Temp voucher to test void lifecycle',
  });
  await ctx.postJson('/api/v1/vouchers/payment/${(tempPv['paymentVoucher'] as Map)['id']}/void', {
    'reason': 'Wrong payee selected',
  });
}
