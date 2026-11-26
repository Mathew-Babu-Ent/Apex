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
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2 Models, SQLite Cache & UI Rendering', () {
    test('InvoiceModel & PurchaseBillModel subtract creditedAmount cleanly in balanceDue', () {
      final inv = InvoiceModel.fromJson({
        'id': 'inv-1',
        'invoiceNumber': 'INV-2026-0001',
        'customerName': 'Gulf B2B',
        'issueDate': '2026-11-25',
        'dueDate': '2026-12-25',
        'subtotal': 100.0,
        'taxAmount': 10.0,
        'total': 110.0,
        'amountPaid': 40.0,
        'creditedAmount': 55.0,
        'status': 'PARTIALLY_PAID',
      });
      expect(inv.balanceDue, closeTo(15.0, 0.001));

      final bill = PurchaseBillModel.fromJson({
        'id': 'bill-1',
        'billNumber': 'BILL-2026-0001',
        'supplier': {'id': 'sup-1', 'name': 'Al-Hilal Traders'},
        'billDate': '2026-11-25',
        'dueDate': '2026-12-25',
        'subtotal': 100.0,
        'taxAmount': 10.0,
        'totalAmount': 110.0,
        'paidAmount': 0.0,
        'creditedAmount': 27.5,
        'status': 'PENDING',
      });
      expect(bill.balanceDue, closeTo(82.5, 0.001));
    });

    test('CreditNoteModel & VendorCreditModel parse items, remainingCredit, and displayStatus', () {
      final cn = CreditNoteModel.fromJson({
        'id': 'cn-1',
        'creditNoteNumber': 'CN-2026-0001',
        'invoice': {'id': 'inv-1', 'invoiceNumber': 'INV-2026-0001'},
        'customer': {'id': 'cust-1', 'name': 'Gulf Electronics'},
        'subtotal': 50.0,
        'taxAmount': 5.0,
        'totalAmount': 55.0,
        'appliedAmount': 20.0,
        'restockItems': true,
        'status': 'PARTIALLY_APPLIED',
        'items': [
          {
            'description': 'HP Victus 16',
            'specifications': 'Returned damaged unit',
            'quantity': 1,
            'unitPrice': 50.0,
            'taxRate': 0.10,
            'taxAmount': 5.0,
            'totalAmount': 55.0,
          },
        ],
      });
      expect(cn.remainingCredit, closeTo(35.0, 0.001));
      expect(cn.displayStatus, 'Partial');
      expect(cn.items.single.specifications, 'Returned damaged unit');

      final vc = VendorCreditModel.fromJson({
        'id': 'vc-1',
        'creditNumber': 'VC-2026-0001',
        'supplier': {'id': 'sup-1', 'name': 'Bahrain Logistics'},
        'subtotal': 25.0,
        'taxAmount': 2.5,
        'totalAmount': 27.5,
        'appliedAmount': 27.5,
        'status': 'APPLIED',
      });
      expect(vc.remainingCredit, 0.0);
      expect(vc.displayStatus, 'Applied');
    });

    test('LocalRepository saves and loads CreditNotes & VendorCredits cleanly in SQLite', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await LocalDatabase.close();
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      final cn = CreditNoteModel(
        id: 'cn-loc-1',
        creditNoteNumber: 'CN-2026-0009',
        invoiceNumber: 'INV-2026-0001',
        customerName: 'Local Test Buyer',
        issueDate: DateTime(2026, 11, 25),
        reason: 'Damaged box',
        subtotal: 50.0,
        taxAmount: 5.0,
        totalAmount: 55.0,
        appliedAmount: 0.0,
        status: 'ISSUED',
        items: [CreditNoteItemModel(description: 'SSD 1TB', quantity: 1, unitPrice: 50.0)],
      );
      await LocalRepository.saveCreditNotes([cn], 'comp-loc');
      final loadedCns = await LocalRepository.loadCreditNotes('comp-loc');
      expect(loadedCns, hasLength(1));
      expect(loadedCns.first.creditNoteNumber, 'CN-2026-0009');
      expect(loadedCns.first.items.single.description, 'SSD 1TB');

      final vc = VendorCreditModel(
        id: 'vc-loc-1',
        creditNumber: 'VC-2026-0004',
        supplierId: 'sup-loc',
        supplierName: 'Gulf Wholesale',
        issueDate: DateTime(2026, 11, 25),
        subtotal: 40.0,
        taxAmount: 4.0,
        totalAmount: 44.0,
        status: 'OPEN',
        items: [VendorCreditItemModel(description: 'Cable pack', quantity: 2, unitCost: 20.0)],
      );
      await LocalRepository.saveVendorCredits([vc], 'comp-loc');
      final loadedVcs = await LocalRepository.loadVendorCredits('comp-loc');
      expect(loadedVcs, hasLength(1));
      expect(loadedVcs.first.creditNumber, 'VC-2026-0004');
      expect(loadedVcs.first.items.single.quantity, 2);

      await LocalDatabase.close();
    });

    testWidgets('InvoicingScreen Credit Notes view and PurchasesScreen Vendor Credits tab render cleanly', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockClient = MockClient((_) async => http.Response('{}', 200));
      final tokenStore = MemoryTokenStore();
      await tokenStore.saveToken('jwt.owner.test');
      await tokenStore.saveSessionJson(jsonEncode({
        'user': {
          'id': 'u1',
          'email': 'owner@apex.bh',
          'fullName': 'Test Owner',
          'isMfaEnabled': true,
          'tosAcceptedVersion': '1.2.1',
        },
        'company': {'id': 'c1', 'name': 'Apex Test WLL', 'currency': 'BHD'},
        'roles': ['Owner'],
        'permissions': ['invoicing.view', 'invoicing.edit', 'purchases.view', 'purchases.create', 'purchases.edit'],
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

      store.creditNotes = [
        CreditNoteModel(
          id: 'cn-w1',
          creditNoteNumber: 'CN-2026-0001',
          invoiceNumber: 'INV-2026-0001',
          customerName: 'Al-Noor Co.',
          issueDate: DateTime(2026, 11, 25),
          reason: 'Returned keyboard',
          subtotal: 30.0,
          taxAmount: 3.0,
          totalAmount: 33.0,
          status: 'ISSUED',
          items: [CreditNoteItemModel(description: 'Mechanical Keyboard', quantity: 1, unitPrice: 30.0)],
        ),
      ];
      store.vendorCredits = [
        VendorCreditModel(
          id: 'vc-w1',
          creditNumber: 'VC-2026-0001',
          billNumber: 'BILL-2026-0001',
          supplierId: 'sup-1',
          supplierName: 'Apex Wholesale WLL',
          issueDate: DateTime(2026, 11, 25),
          reason: 'Price allowance',
          subtotal: 20.0,
          taxAmount: 2.0,
          totalAmount: 22.0,
          status: 'OPEN',
        ),
      ];

      // 1. Test InvoicingScreen -> Credit Notes view & Full-Page Hub
      await tester.pumpWidget(
        ApexScope(
          apiClient: apiClient,
          authService: authService,
          updateService: updateService,
          apexStore: store,
          hardwareService: HardwareService(tokenStore: tokenStore),
          child: const MaterialApp(home: Scaffold(body: InvoicingScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Credit Notes (1)'));
      await tester.pumpAndSettle();
      expect(find.text('CN-2026-0001'), findsOneWidget);

      await tester.tap(find.text('CN-2026-0001'));
      await tester.pumpAndSettle();
      expect(find.text('TAX CREDIT NOTE'), findsOneWidget);
      expect(find.text('Apply to Invoice'), findsOneWidget);

      // 2. Test PurchasesScreen -> Vendor Credits tab
      await tester.pumpWidget(
        ApexScope(
          apiClient: apiClient,
          authService: authService,
          updateService: updateService,
          apexStore: store,
          hardwareService: HardwareService(tokenStore: tokenStore),
          child: const MaterialApp(home: Scaffold(body: PurchasesScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Vendor Credits (1)'));
      await tester.pumpAndSettle();
      expect(find.text('VC-2026-0001'), findsOneWidget);
      expect(find.text('Apex Wholesale WLL'), findsOneWidget);
    });
  });
}
