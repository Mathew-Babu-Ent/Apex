import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/database/local_repository.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/hardware_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';
import 'package:frontend/core/sync/sync_engine.dart';
import 'package:frontend/modules/invoicing/invoicing_screen.dart';
import 'package:frontend/modules/purchases/purchases_screen.dart';

void main() {
  sqfliteFfiInit();

  group('Phase 3 Estimates & Purchase Orders Tests', () {
    test('EstimateModel & PurchaseOrderModel parse items, conversion refs, and displayStatus cleanly', () {
      final est = EstimateModel.fromJson({
        'id': 'est-1',
        'estimateNumber': 'EST-2026-0001',
        'customer': {'id': 'cust-1', 'name': 'Gulf Tech WLL'},
        'subject': 'Workstation Supply Q4',
        'issueDate': '2026-11-01T00:00:00Z',
        'expiryDate': '2026-12-01T00:00:00Z',
        'templateFamily': 'CLASSIC_EXEC',
        'isTaxInclusive': false,
        'subtotal': 350.0,
        'taxAmount': 35.0,
        'totalAmount': 385.0,
        'status': 'SENT',
        'items': [
          {
            'description': 'Dell Precision 5680',
            'specifications': '32GB RAM / 1TB SSD',
            'quantity': 2,
            'unitPrice': 180.0,
            'discountAmount': 10.0,
            'taxRate': 0.1,
            'taxAmount': 35.0,
            'totalAmount': 385.0,
          },
        ],
      });

      expect(est.estimateNumber, 'EST-2026-0001');
      expect(est.customerName, 'Gulf Tech WLL');
      expect(est.displayStatus, 'Sent');
      expect(est.isConverted, isFalse);
      expect(est.items.first.specifications, '32GB RAM / 1TB SSD');

      final po = PurchaseOrderModel.fromJson({
        'id': 'po-1',
        'poNumber': 'PO-2026-0004',
        'supplier': {'id': 'sup-1', 'name': 'Bahrain Tech Wholesale'},
        'expenseAccount': {'id': 'acc-5010', 'code': '5010', 'name': 'Cost of Goods Sold'},
        'orderDate': '2026-11-10T00:00:00Z',
        'expectedDate': '2026-11-18T00:00:00Z',
        'subtotal': 600.0,
        'taxAmount': 60.0,
        'totalAmount': 660.0,
        'status': 'BILLED',
        'convertedBillId': 'bill-99',
        'items': [
          {
            'description': 'Dell Precision 5680 Restock',
            'quantity': 5,
            'receivedQty': 5,
            'unitCost': 120.0,
            'taxRate': 0.1,
            'taxAmount': 60.0,
            'totalAmount': 660.0,
          },
        ],
      });

      expect(po.poNumber, 'PO-2026-0004');
      expect(po.supplierName, 'Bahrain Tech Wholesale');
      expect(po.expenseAccountCode, '5010');
      expect(po.displayStatus, 'Billed');
      expect(po.isBilled, isTrue);
      expect(po.items.first.receivedQty, 5.0);
    });

    test('LocalRepository persists and reloads Estimates & Purchase Orders cleanly in SQLite', () async {
      databaseFactory = databaseFactoryFfi;
      await LocalDatabase.close();
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      final est = EstimateModel(
        id: 'est-loc-1',
        estimateNumber: 'EST-2026-0010',
        customerName: 'Apex Client',
        subject: 'Custom POS Setup',
        issueDate: DateTime(2026, 11, 20),
        expiryDate: DateTime(2026, 12, 20),
        subtotal: 200.0,
        taxAmount: 20.0,
        totalAmount: 220.0,
        status: 'DRAFT',
        items: [EstimateItemModel(description: 'POS Terminal Bundle', quantity: 1, unitPrice: 200.0)],
      );
      await LocalRepository.saveEstimates([est], 'comp-p3');
      final loadedEst = await LocalRepository.loadEstimates('comp-p3');
      expect(loadedEst.length, 1);
      expect(loadedEst.first.estimateNumber, 'EST-2026-0010');
      expect(loadedEst.first.items.length, 1);

      final po = PurchaseOrderModel(
        id: 'po-loc-1',
        poNumber: 'PO-2026-0012',
        supplierId: 'sup-1',
        supplierName: 'Al-Bahrain Supplies',
        orderDate: DateTime(2026, 11, 21),
        subtotal: 300.0,
        taxAmount: 30.0,
        totalAmount: 330.0,
        status: 'ISSUED',
        items: [PurchaseOrderItemModel(description: 'Thermal Paper Rolls', quantity: 10, unitCost: 30.0)],
      );
      await LocalRepository.savePurchaseOrders([po], 'comp-p3');
      final loadedPo = await LocalRepository.loadPurchaseOrders('comp-p3');
      expect(loadedPo.length, 1);
      expect(loadedPo.first.poNumber, 'PO-2026-0012');
      expect(loadedPo.first.items.length, 1);

      await LocalDatabase.close();
    });

    testWidgets('InvoicingScreen Estimates Smart View & PurchasesScreen Purchase Orders tab render without overflow',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final mockClient = MockClient((req) async => http.Response(jsonEncode({}), 200));
      final tokenStore = MemoryTokenStore();
      await tokenStore.saveToken('test-jwt');
      await tokenStore.saveSessionJson(jsonEncode({
        'user': {
          'id': 'usr-1',
          'email': 'owner@apex.bh',
          'fullName': 'Test Owner',
          'isMfaEnabled': true,
          'tosAcceptedVersion': '1.2.1',
        },
        'company': {'id': 'comp-1', 'name': 'Apex Test WLL', 'currency': 'BHD'},
        'roles': ['Owner'],
        'permissions': ['invoicing.view', 'invoicing.create', 'invoicing.edit', 'purchases.view', 'purchases.create', 'purchases.edit'],
      }));

      final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
      final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
      await authService.initialize();
      final updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
      final syncEngine = SyncEngine(apiClient: apiClient, autoStart: false);
      final store = ApexStore(
        apiClient: apiClient,
        authService: authService,
        updateService: updateService,
        syncEngine: syncEngine,
      );

      store.estimates = [
        EstimateModel(
          id: 'est-ui-1',
          estimateNumber: 'EST-2026-0005',
          customerName: 'Dana Hospitality',
          subject: 'POS Software Rollout',
          issueDate: DateTime(2026, 11, 22),
          expiryDate: DateTime(2026, 12, 22),
          subtotal: 500.0,
          taxAmount: 50.0,
          totalAmount: 550.0,
          status: 'SENT',
          items: [
            EstimateItemModel(
              description: 'Touchscreen POS Bundle',
              specifications: '15.6 inch Dual Display',
              quantity: 2,
              unitPrice: 250.0,
            ),
          ],
        ),
      ];

      store.purchaseOrders = [
        PurchaseOrderModel(
          id: 'po-ui-1',
          poNumber: 'PO-2026-0009',
          supplierId: 'sup-1',
          supplierName: 'Gulf Hardware Distributors',
          orderDate: DateTime(2026, 11, 22),
          expectedDate: DateTime(2026, 11, 29),
          subtotal: 400.0,
          taxAmount: 40.0,
          totalAmount: 440.0,
          status: 'ISSUED',
          items: [
            PurchaseOrderItemModel(description: 'Barcode Scanners', quantity: 10, unitCost: 40.0),
          ],
        ),
      ];

      await tester.pumpWidget(
        ApexScope(
          apiClient: apiClient,
          authService: authService,
          apexStore: store,
          updateService: updateService,
          hardwareService: HardwareService(tokenStore: tokenStore),
          child: const MaterialApp(home: Scaffold(body: InvoicingScreen())),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Estimates Smart View and open Estimate Hub
      await tester.tap(find.text('Estimates (1)'));
      await tester.pumpAndSettle();
      expect(find.text('EST-2026-0005'), findsOneWidget);

      await tester.tap(find.text('EST-2026-0005'));
      await tester.pumpAndSettle();
      expect(find.text('Convert to Invoice'), findsOneWidget);
      expect(find.text('SALES ESTIMATE'), findsOneWidget);

      // Render PurchasesScreen -> Purchase Orders tab
      await tester.pumpWidget(
        ApexScope(
          apiClient: apiClient,
          authService: authService,
          apexStore: store,
          updateService: updateService,
          hardwareService: HardwareService(tokenStore: tokenStore),
          child: const MaterialApp(home: Scaffold(body: PurchasesScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Purchase Orders (1)'));
      await tester.pumpAndSettle();
      expect(find.text('PO-2026-0009'), findsOneWidget);
      expect(find.text('Gulf Hardware Distributors'), findsOneWidget);
    });
  });
}
