import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/main.dart';
import 'sim_context.dart';

/// Phase 5 (Days 25–30): Boot live Flutter Windows app against the populated
/// 1-month company, disconnect network, queue real offline operations into
/// disk SQLite WAL (`sync_outbox`), reconnect, push cleanly, test idempotency
/// replay protection, and verify 24-entity `/sync/pull` parity.
Future<void> runPhase5OfflineSyncBurst(
  WidgetTester tester,
  MonthSimContext ctx, {
  required TokenStore tokenStore,
  required ApiClient apiClient,
  Key? forensicBoundaryKey,
}) async {
  Widget app = ApexApp(
    tokenStore: tokenStore,
    apiClient: apiClient,
  );
  if (forensicBoundaryKey != null) {
    app = RepaintBoundary(key: forensicBoundaryKey, child: app);
  }
  await tester.pumpWidget(app);

  // Sign in as the freshly created 1-month company Owner through real AuthScreen UI!
  await pumpUntilFound(tester, find.text('Sign In to Apex Workspace'));
  await tester.enterText(
    find.widgetWithText(TextField, 'Email Address *'),
    ctx.ownerEmail,
  );
  await tester.enterText(
    find.widgetWithText(TextField, 'Password *'),
    ctx.ownerPassword,
  );
  await tester.tap(find.text('Sign In to Apex Workspace'));
  await tester.pump();

  // Wait for initial sync + Dashboard mount
  await pumpUntilFound(tester, find.text('Dashboard'));
  await pumpUntilFound(tester, find.text('Inventory'));

  final shellContext = tester.element(find.text('Dashboard').first);
  final ApexStore store = ApexScope.of(shellContext).apexStore;

  // Ensure initial login refreshAll() + hydration settles completely before disconnecting network
  await store.refreshAll(backgroundIfCached: false);
  await store.syncEngine.pullNow();
  await store.hydrateFromLocalStorage(ctx.companyId);
  await tester.pumpAndSettle();
  expect(store.products.length, greaterThanOrEqualTo(20));
  expect(store.chartOfAccounts.length, greaterThanOrEqualTo(10));
  expect(
    store.invoices,
    isNotEmpty,
    reason: 'Expected invoices after refresh/pull; lastError=${store.lastError}',
  );

  // --- Simulate Offline Network Loss ---
  apiClient.updateBaseUrl('http://127.0.0.1:1');

  // 1. Offline Customer
  final offCust = await store.createCustomer({
    'name': 'Offline Month-End Customer W.L.L.',
    'category': 'CUSTOMER',
    'phone': '+97333554433',
  });
  expect(offCust.success, isTrue);

  // 2. Offline Expense
  final offExp = await store.createExpense({
    'categoryId': ctx.expenseCategoryIds.first,
    'description': 'Offline Ice Bag Emergency Purchase',
    'amount': 4.500,
    'taxAmount': 0.450,
    'paymentMethod': 'PETTY_CASH',
  });
  expect(offExp.success, isTrue);

  // 3. Offline POS Cash Sale (with exact 3-decimal tax calculation)
  final latteProduct = store.products.firstWhere((p) => p.sku == 'RB-101');
  final latteCartItem = CartItemModel(product: latteProduct, quantity: 1);
  final latteTotal = double.parse(latteCartItem.lineTotal.toStringAsFixed(3));
  final offSale = await store.checkoutPos(
    items: [latteCartItem],
    payments: [
      {'method': 'CASH', 'amount': latteTotal},
    ],
    discountTotal: 0.0,
  );
  expect(offSale.success, isTrue);

  // 4. Offline Estimate
  final offEst = await store.createEstimate({
    'expiryDate': DateTime.now().toUtc().add(const Duration(days: 20)).toIso8601String().split('T').first,
    'items': [
      {'description': 'Offline Event Catering Quote', 'quantity': 2, 'unitPrice': 25.000, 'taxRate': 0.10},
    ],
  });
  expect(offEst.success, isTrue);

  // 5. Offline Credit Note
  final offCn = await store.createCreditNote({
    'items': [
      {'description': 'Offline Sample Refund Credit', 'quantity': 1, 'unitPrice': 3.000, 'taxRate': 0.10},
    ],
  });
  expect(offCn.success, isTrue);

  // 6. Offline Purchase Order
  final offPo = await store.createPurchaseOrder({
    'supplierId': ctx.supplierIds.first,
    'items': [
      {
        'productId': latteProduct.id,
        'description': 'Offline Emergency Syrup Order',
        'quantity': 6,
        'unitCost': 0.850,
        'taxRate': 0.10,
      },
    ],
  });
  expect(offPo.success, isTrue);

  // 7. Offline Bank Reconciliation Draft
  final offBr = await store.createBankReconciliation({
    'bankAccountId': ctx.accountsByCode['1020'],
    'statementDate': MonthSimContext.dateOnlyDaysAgo(0),
    'statementBalance': 17450.000,
    'rawStatement': 'Date,Reference,Description,Amount\n${MonthSimContext.dateOnlyDaysAgo(0)},OFF-1,OFFLINE FEE TEST,-1.500',
  });
  expect(offBr.success, isTrue);

  await tester.pump(const Duration(milliseconds: 100));
  expect(store.syncEngine.pendingCount, greaterThanOrEqualTo(7));
  expect(store.customers.any((c) => c.name == 'Offline Month-End Customer W.L.L.'), isTrue);

  // --- Restore Network & Flush Atomic Sync Outbox ---
  apiClient.updateBaseUrl(ctx.apiUrl);
  await store.syncEngine.syncNow();
  expect(
    store.syncEngine.lastError,
    isNull,
    reason: 'SyncEngine.syncNow() failed after offline burst: ${store.syncEngine.lastError}',
  );
  expect(store.syncEngine.pendingCount, equals(0));

  // Verify Sync Idempotency Replay Guard (re-posting same mutation UUID returns cached success, no duplicates!)
  final token = await tokenStore.readToken();
  final hexTail = (DateTime.now().millisecondsSinceEpoch & 0xffffffffffff)
      .toRadixString(16)
      .padLeft(12, '0');
  final replayMutationId = 'aaaaaaaa-bbbb-4ccc-8ddd-$hexTail';
  final replayEntityId = '11111111-2222-4333-8444-$hexTail';
  final clientTs = DateTime.now().toUtc().toIso8601String();
  final syncPayload = {
    'mutations': [
      {
        'id': replayMutationId,
        'entityType': 'CUSTOMER',
        'action': 'CREATE',
        'entityId': replayEntityId,
        'payload': {'name': 'Idempotency Check Client', 'category': 'CUSTOMER'},
        'clientTimestamp': clientTs,
      },
    ],
  };

  final firstPush = await http.post(
    Uri.parse('${ctx.apiUrl}/api/v1/sync/push'),
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    },
    body: jsonEncode(syncPayload),
  );
  expect(firstPush.statusCode, equals(200));

  final replayPush = await http.post(
    Uri.parse('${ctx.apiUrl}/api/v1/sync/push'),
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    },
    body: jsonEncode(syncPayload),
  );
  expect(replayPush.statusCode, equals(200));
  final custsAfterReplay = await ctx.getJson('/api/v1/customers', token: token);
  final idempMatches = (custsAfterReplay['customers'] as List)
      .where((c) => (c as Map)['name'] == 'Idempotency Check Client')
      .length;
  expect(idempMatches, equals(1));

  // Verify 24-entity `/sync/pull` parity after flushing all offline records
  final pullResp = await http.get(
    Uri.parse('${ctx.apiUrl}/api/v1/sync/pull?limit=500'),
    headers: {'Authorization': 'Bearer $token'},
  );
  expect(pullResp.statusCode, equals(200));
  final pullJson = jsonDecode(pullResp.body) as Map<String, dynamic>;
  for (final key in [
    'products',
    'categories',
    'suppliers',
    'customers',
    'accounts',
    'journalEntries',
    'sales',
    'expenses',
    'expenseCategories',
    'recurringExpenses',
    'members',
    'roles',
    'activityLogs',
    'stockMovements',
    'invoices',
    'creditNotes',
    'estimates',
    'deliveryNotes',
    'receiptVouchers',
    'paymentVouchers',
    'purchaseBills',
    'purchaseOrders',
    'vendorCredits',
    'bankReconciliations',
  ]) {
    expect(pullJson.containsKey(key), isTrue, reason: 'Missing $key in /sync/pull');
    expect((pullJson[key] as List), isNotEmpty, reason: 'Expected $key to be populated after 30-day sim');
  }
}
