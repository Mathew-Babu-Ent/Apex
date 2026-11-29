import 'package:flutter_test/flutter_test.dart';
import 'sim_context.dart';

double _round3(double v) => double.parse(v.toStringAsFixed(3));

/// Phase 3 (Days 9–16): Multi-day POS shifts across Cash, Card, BenefitPay,
/// split-tender, & Customer Credit/Tab checkouts; Customer directory & tab top-ups;
/// Estimates -> Delivery Notes -> Invoices -> Receipt Vouchers -> Credit Notes.
Future<void> runPhase3SalesPosCrm(MonthSimContext ctx) async {
  // 1. Customers (Corporate, Walk-In, Tab Account) + patch + directory check
  final customerSpecs = [
    {'name': 'Bahrain Bay Towers W.L.L.', 'category': 'CORPORATE', 'email': 'finance@bahrainbay.bh', 'phone': '+97317102030'},
    {'name': 'Amna Al-Dosari (VIP Tab)', 'category': 'TAB', 'email': 'amna@dosari.bh', 'phone': '+97339203040'},
    {'name': 'Riffa Views Sports Club', 'category': 'CORPORATE', 'email': 'procurement@riffaviews.bh', 'phone': '+97317405060'},
  ];
  for (final c in customerSpecs) {
    final res = await ctx.postJson('/api/v1/customers', c);
    ctx.customerIds.add((res['customer'] as Map)['id'] as String);
  }
  final corpCustomerId = ctx.customerIds[1];
  final tabCustomerId = ctx.customerIds[2];
  await ctx.patchJson('/api/v1/customers/$corpCustomerId', {'notes': 'VIP corporate net-14 buyer'});

  // 2. Customer Tab Transactions (CHARGE + COLLECT_PAYMENT + statement verification)
  await ctx.postJson('/api/v1/customers/$tabCustomerId/tab-transactions', {
    'action': 'CHARGE',
    'amount': 12.500,
    'paymentMethod': 'CASH',
    'description': 'Morning cold brew pitcher tab charge',
  });
  await ctx.postJson('/api/v1/customers/$tabCustomerId/tab-transactions', {
    'action': 'COLLECT_PAYMENT',
    'amount': 7.500,
    'paymentMethod': 'BANK',
    'description': 'BenefitPay partial tab settlement',
  });
  final stmt = await ctx.getJson('/api/v1/customers/$tabCustomerId/statement');
  expect(stmt, isNotEmpty);

  // 3. Multi-Day POS Shifts (Open -> Mixed Tender Checkouts -> Close Shift Drawer)
  final methods = ['CASH', 'CARD', 'BENEFIT_PAY', 'CREDIT'];
  final saleSkus = ['RB-101', 'RB-102', 'RB-103', 'RB-301', 'RB-302', 'RB-201'];

  for (int day = 0; day < ctx.posDaysToSimulate; day++) {
    final openRes = await ctx.postJson('/api/v1/pos/sessions/open', {'openingFloat': 50.000});
    final sessionId = (openRes['session'] as Map)['id'] as String;
    var expectedCashInSession = 50.000;

    for (int txIdx = 0; txIdx < ctx.checkoutsPerDay; txIdx++) {
      final skuA = saleSkus[(day + txIdx) % saleSkus.length];
      final skuB = saleSkus[(day + txIdx + 2) % saleSkus.length];
      final pA = ctx.productsBySku[skuA]!;
      final pB = ctx.productsBySku[skuB]!;

      // Refresh latest selling price for RB-101 updated to 2.700 in Phase 2
      final priceA = skuA == 'RB-101' ? 2.700 : MonthSimContext.parseBhd(pA['sellingPrice']);
      final priceB = skuB == 'RB-101' ? 2.700 : MonthSimContext.parseBhd(pB['sellingPrice']);
      final taxA = MonthSimContext.parseBhd(pA['taxRate']);
      final taxB = MonthSimContext.parseBhd(pB['taxRate']);

      final subA = _round3(priceA * 2);
      final vatA = _round3(subA * taxA);
      final subB = _round3(priceB * 1);
      final vatB = _round3(subB * taxB);
      final total = _round3(subA + vatA + subB + vatB);

      final method = methods[(day + txIdx) % methods.length];
      final isSplit = txIdx % 4 == 1;

      final List<Map<String, dynamic>> payments;
      if (isSplit) {
        final cashPart = _round3(total * 0.4);
        final cardPart = _round3(total - cashPart);
        expectedCashInSession = _round3(expectedCashInSession + cashPart);
        payments = [
          {'method': 'CASH', 'amount': cashPart},
          {'method': 'CARD', 'amount': cardPart, 'reference': 'POS-TERM-$day-$txIdx'},
        ];
      } else {
        if (method == 'CASH') {
          expectedCashInSession = _round3(expectedCashInSession + total);
        }
        payments = [
          {
            'method': method,
            'amount': total,
            if (method != 'CASH') 'reference': '$method-$day-$txIdx',
          },
        ];
      }

      final checkoutRes = await ctx.postJson('/api/v1/pos/checkout', {
        'sessionId': sessionId,
        if (method == 'CREDIT') 'customerId': corpCustomerId,
        'items': [
          {'productId': pA['id'], 'quantity': 2, 'discount': 0},
          {'productId': pB['id'], 'quantity': 1, 'discount': 0},
        ],
        'payments': payments,
        'discountTotal': 0,
      });
      if (day == 0 && txIdx == 0) {
        final saleId = (checkoutRes['saleId'] ?? (checkoutRes['sale'] as Map?)?['id']) as String;
        final singleSale = await ctx.getJson('/api/v1/pos/sales/$saleId');
        expect((singleSale['sale'] as Map)['id'], equals(saleId));
      }
    }

    final closeRes = await ctx.postJson('/api/v1/pos/sessions/$sessionId/close', {
      'closingCash': expectedCashInSession,
    });
    expect(closeRes['isBalanced'], isTrue);
  }

  final salesList = await ctx.getJson('/api/v1/pos/sales?limit=20');
  expect((salesList['sales'] as List).length, greaterThanOrEqualTo(10));

  // 4. Estimates -> Edit -> Status Transitions -> Convert to Tax Invoice
  final dueDate = DateTime.now().toUtc().add(const Duration(days: 14)).toIso8601String();
  final expiryDate = DateTime.now().toUtc().add(const Duration(days: 30)).toIso8601String();
  final estRes = await ctx.postJson('/api/v1/estimates', {
    'customerId': corpCustomerId,
    'subject': 'Q4 Office Espresso Program Quote',
    'expiryDate': expiryDate,
    'status': 'DRAFT',
    'items': [
      {
        'productId': ctx.productsBySku['RB-202']!['id'],
        'description': 'Colombia Huila Roast 1kg',
        'quantity': 4,
        'unitPrice': 16.000,
        'taxRate': 0.10,
      },
    ],
  });
  final estId = (estRes['estimate'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/estimates/$estId', {'subject': 'Q4 Corporate Espresso Quote (Revised)'});
  await ctx.patchJson('/api/v1/estimates/$estId/status', {'status': 'SENT'});
  await ctx.patchJson('/api/v1/estimates/$estId/status', {'status': 'ACCEPTED'});
  final convEst = await ctx.postJson('/api/v1/estimates/$estId/convert', {
    'dueDate': dueDate,
    'paymentTerms': 'Net 14',
    'notes': 'Converted from approved corporate estimate',
  });
  final convertedInvId = (convEst['invoice'] as Map)['id'] as String;
  ctx.invoiceIds.add(convertedInvId);

  // 5. Delivery Note (Create from converted invoice -> DISPATCHED -> DELIVERED)
  final dnRes = await ctx.postJson('/api/v1/delivery-notes', {
    'invoiceId': convertedInvId,
    'shippingAddress': 'Bahrain Bay North Tower, Floor 12',
    'driverName': 'Hassan Isa',
    'vehicleNumber': 'BH-44912',
  });
  final dnId = (dnRes['deliveryNote'] as Map)['id'] as String;
  await ctx.getJson('/api/v1/delivery-notes/$dnId');
  await ctx.patchJson('/api/v1/delivery-notes/$dnId/status', {'status': 'DISPATCHED'});
  await ctx.patchJson('/api/v1/delivery-notes/$dnId/status', {
    'status': 'DELIVERED',
    'receivedByName': 'Facility Manager',
  });

  // 6. Direct Tax Invoice (Edit Draft -> Mark Sent -> Cancel a separate draft) + Receipt Vouchers + Credit Notes
  final invRes = await ctx.postJson('/api/v1/invoices', {
    'customerId': ctx.customerIds.first,
    'dueDate': dueDate,
    'subject': 'Monthly Hotel Bean Catering',
    'paymentTerms': 'Net 14',
    'lines': [
      {
        'productId': ctx.productsBySku['RB-203']!['id'],
        'description': 'Brazil Santos Espresso 1kg',
        'quantity': 5,
        'unitPrice': 14.500,
        'taxRate': 0.10,
      },
      {
        'productId': ctx.productsBySku['RB-204']!['id'],
        'description': 'Decaf Sugarcane EA 250g',
        'quantity': 2,
        'unitPrice': 6.900,
        'taxRate': 0.00,
      },
    ],
  });
  final hotelInvId = (invRes['invoice'] as Map)['id'] as String;
  ctx.invoiceIds.add(hotelInvId);
  await ctx.putJson('/api/v1/invoices/$hotelInvId', {'notes': 'Confirmed PO #GH-8812'});
  await ctx.patchJson('/api/v1/invoices/$hotelInvId/status', {
    'status': 'PARTIALLY_PAID',
    'amountPaid': 40.000,
    'paymentMethod': 'BANK',
  });

  // Disposable invoice cancel test
  final cancelInv = await ctx.postJson('/api/v1/invoices', {
    'customerId': ctx.customerIds.first,
    'dueDate': dueDate,
    'subject': 'Draft To Cancel',
    'lines': [
      {'description': 'Cancel line item', 'quantity': 1, 'unitPrice': 10.000, 'taxRate': 0.10},
    ],
  });
  await ctx.postJson('/api/v1/invoices/${(cancelInv['invoice'] as Map)['id']}/cancel', {
    'reason': 'Client rescheduled event',
  });

  // Official Receipt Voucher against convertedInvId + void a disposable RV
  final rvRes = await ctx.postJson('/api/v1/vouchers/receipt', {
    'customerId': corpCustomerId,
    'invoiceId': convertedInvId,
    'paymentMethod': 'BANK',
    'amount': 35.000,
    'reference': 'CHQ-BB-9901',
    'notes': 'Partial settlement on corporate espresso invoice',
  });
  final rvId = (rvRes['receiptVoucher'] as Map)['id'] as String;
  await ctx.getJson('/api/v1/vouchers/receipt/$rvId');

  final tempRv = await ctx.postJson('/api/v1/vouchers/receipt', {
    'customerId': corpCustomerId,
    'paymentMethod': 'CASH',
    'amount': 4.000,
    'notes': 'Mistaken cash voucher',
  });
  await ctx.postJson('/api/v1/vouchers/receipt/${(tempRv['receiptVoucher'] as Map)['id']}/void', {
    'reason': 'Duplicate receipt voucher test',
  });

  // Credit Notes: create + restock + apply to hotelInvId, standalone refund, and void
  final cnApply = await ctx.postJson('/api/v1/credit-notes', {
    'customerId': ctx.customerIds.first,
    'reason': 'Returned unopened 1kg bag',
    'restockItems': true,
    'applyToInvoice': false,
    'items': [
      {
        'productId': ctx.productsBySku['RB-203']!['id'],
        'description': 'Brazil Santos Espresso 1kg',
        'quantity': 1,
        'unitPrice': 14.500,
        'taxRate': 0.10,
      },
    ],
  });
  final cnApplyId = (cnApply['creditNote'] as Map)['id'] as String;
  await ctx.postJson('/api/v1/credit-notes/$cnApplyId/apply', {
    'invoiceId': hotelInvId,
    'amount': 15.950,
  });

  final cnRefund = await ctx.postJson('/api/v1/credit-notes', {
    'customerId': corpCustomerId,
    'reason': 'Goodwill tasting discount refund',
    'restockItems': false,
    'applyToInvoice': false,
    'items': [
      {'description': 'Quality Courtesy Refund', 'quantity': 1, 'unitPrice': 8.000, 'taxRate': 0.00},
    ],
  });
  await ctx.postJson('/api/v1/credit-notes/${(cnRefund['creditNote'] as Map)['id']}/refund', {
    'amount': 8.000,
    'paymentMethod': 'BANK',
    'notes': 'Refunded via IBAN transfer',
  });

  final cnVoid = await ctx.postJson('/api/v1/credit-notes', {
    'customerId': corpCustomerId,
    'reason': 'Test void credit note',
    'restockItems': false,
    'applyToInvoice': false,
    'items': [
      {'description': 'Void Test CN', 'quantity': 1, 'unitPrice': 3.000, 'taxRate': 0.00},
    ],
  });
  await ctx.postJson('/api/v1/credit-notes/${(cnVoid['creditNote'] as Map)['id']}/void', {
    'reason': 'Entered on wrong customer',
  });
}
