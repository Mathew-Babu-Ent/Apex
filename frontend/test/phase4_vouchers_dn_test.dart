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
import 'package:frontend/core/utils/receipt_pdf_helper.dart';
import 'package:frontend/modules/invoicing/invoicing_screen.dart';
import 'package:frontend/modules/purchases/purchases_screen.dart';

void main() {
  sqfliteFfiInit();

  group('Phase 4 Receipt/Payment Vouchers & Delivery Notes Tests', () {
    test('Models & PDF builders generate standardized Vouchers & strictly Price-Redacted Delivery Notes', () {
      final rv = ReceiptVoucherModel.fromJson({
        'id': 'rv-1',
        'voucherNumber': 'RV-2026-0001',
        'customer': {'id': 'c1', 'name': 'Bahrain National Bank'},
        'invoice': {'id': 'inv-1', 'invoiceNumber': 'INV-2026-0001'},
        'issueDate': '2026-11-25T00:00:00Z',
        'paymentMethod': 'SPLIT',
        'cashAmount': 100.0,
        'bankAmount': 150.0,
        'amount': 250.0,
        'reference': 'CHQ-1002',
        'status': 'POSTED',
      });
      expect(rv.voucherNumber, 'RV-2026-0001');
      expect(rv.displayStatus, 'Posted');

      final pv = PaymentVoucherModel.fromJson({
        'id': 'pv-1',
        'voucherNumber': 'PV-2026-0003',
        'supplier': {'id': 's1', 'name': 'Seef Importers'},
        'bill': {'id': 'b1', 'billNumber': 'BILL-2026-0002'},
        'issueDate': '2026-11-25T00:00:00Z',
        'paymentMethod': 'BANK',
        'cashAmount': 0.0,
        'bankAmount': 120.0,
        'amount': 120.0,
        'status': 'POSTED',
      });
      expect(pv.voucherNumber, 'PV-2026-0003');
      expect(pv.billNumber, 'BILL-2026-0002');

      final dn = DeliveryNoteModel.fromJson({
        'id': 'dn-1',
        'dnNumber': 'DN-2026-0008',
        'customer': {'id': 'c1', 'name': 'Bahrain National Bank'},
        'invoice': {'id': 'inv-1', 'invoiceNumber': 'INV-2026-0001'},
        'deliveryDate': '2026-11-25T00:00:00Z',
        'shippingAddress': 'Diplomatic Area, Manama',
        'driverName': 'Hassan Ali',
        'vehicleNumber': 'BH-48210',
        'status': 'DISPATCHED',
        'items': [
          {
            'description': 'Lenovo ThinkPad T14 Gen 5',
            'specifications': 'Core Ultra 7 / 32GB / 1TB NVMe',
            'orderedQty': 2,
            'dispatchedQty': 2,
          },
        ],
      });
      expect(dn.dnNumber, 'DN-2026-0008');
      expect(dn.displayStatus, 'Dispatched');

      // Generate Voucher PDF & Price-Redacted Delivery Note PDF
      final rvPdf = ReceiptPdfHelper.buildVoucherPdf(
        companyName: 'Apex ERP WLL',
        isReceiptVoucher: true,
        voucherNumber: rv.voucherNumber,
        dateStr: '2026-11-25',
        partyLabel: rv.customerName,
        paymentMethod: rv.paymentMethod,
        amount: rv.amount,
        cashAmount: rv.cashAmount,
        bankAmount: rv.bankAmount,
      );
      final rvText = latin1.decode(rvPdf);
      expect(rvText, startsWith('%PDF-1.4'));
      expect(rvText, contains('OFFICIAL RECEIPT VOUCHER'));
      expect(rvText, contains('BHD 250.000'));

      final dnPdf = ReceiptPdfHelper.buildDeliveryNotePdf(
        companyName: 'Apex ERP WLL',
        dnNumber: dn.dnNumber,
        deliveryDateStr: '2026-11-25',
        customerName: dn.customerName,
        invoiceNumber: dn.invoiceNumber,
        shippingAddress: dn.shippingAddress,
        driverName: dn.driverName,
        vehicleNumber: dn.vehicleNumber,
        items: dn.items
            .map((i) => (
                  description: i.description,
                  specifications: i.specifications,
                  orderedQty: i.orderedQty,
                  dispatchedQty: i.dispatchedQty,
                ))
            .toList(),
      );
      final dnText = latin1.decode(dnPdf);
      expect(dnText, startsWith('%PDF-1.4'));
      expect(dnText, contains('DELIVERY NOTE'));
      expect(dnText, isNot(contains('BHD')));
    });

    test('LocalRepository saves and loads ReceiptVouchers, PaymentVouchers & DeliveryNotes in SQLite', () async {
      databaseFactory = databaseFactoryFfi;
      await LocalDatabase.close();
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      final rv = ReceiptVoucherModel(
        id: 'rv-loc-1',
        voucherNumber: 'RV-2026-0100',
        customerName: 'Apex Client',
        issueDate: DateTime(2026, 11, 25),
        amount: 95.0,
      );
      await LocalRepository.saveReceiptVouchers([rv], 'comp-p4');
      expect((await LocalRepository.loadReceiptVouchers('comp-p4')).first.voucherNumber, 'RV-2026-0100');

      final pv = PaymentVoucherModel(
        id: 'pv-loc-1',
        voucherNumber: 'PV-2026-0200',
        supplierName: 'Gulf Supplier',
        issueDate: DateTime(2026, 11, 25),
        amount: 60.0,
      );
      await LocalRepository.savePaymentVouchers([pv], 'comp-p4');
      expect((await LocalRepository.loadPaymentVouchers('comp-p4')).first.voucherNumber, 'PV-2026-0200');

      final dn = DeliveryNoteModel(
        id: 'dn-loc-1',
        dnNumber: 'DN-2026-0300',
        customerName: 'Apex Client',
        deliveryDate: DateTime(2026, 11, 25),
        items: [DeliveryNoteItemModel(description: 'Monitor 27"', orderedQty: 3, dispatchedQty: 3)],
      );
      await LocalRepository.saveDeliveryNotes([dn], 'comp-p4');
      final loadedDn = await LocalRepository.loadDeliveryNotes('comp-p4');
      expect(loadedDn.first.dnNumber, 'DN-2026-0300');
      expect(loadedDn.first.items.length, 1);

      await LocalDatabase.close();
    });

    testWidgets('InvoicingScreen Delivery Notes & Receipt Vouchers + PurchasesScreen Payment Vouchers render without overflow',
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
          'tosAcceptedVersion': '1.2.2',
        },
        'company': {'id': 'comp-1', 'name': 'Apex Test WLL', 'currency': 'BHD'},
        'roles': ['Owner'],
        'permissions': ['invoicing.view', 'invoicing.create', 'invoicing.edit', 'purchases.view', 'purchases.create', 'purchases.edit', 'purchases.pay'],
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

      store.deliveryNotes = [
        DeliveryNoteModel(
          id: 'dn-ui-1',
          dnNumber: 'DN-2026-0001',
          customerName: 'Bahrain National Bank',
          invoiceNumber: 'INV-2026-0001',
          deliveryDate: DateTime(2026, 11, 25),
          driverName: 'Hassan Ali',
          status: 'PENDING',
          items: [DeliveryNoteItemModel(description: 'ThinkPad T14', orderedQty: 2, dispatchedQty: 2)],
        ),
      ];
      store.receiptVouchers = [
        ReceiptVoucherModel(
          id: 'rv-ui-1',
          voucherNumber: 'RV-2026-0001',
          customerName: 'Bahrain National Bank',
          issueDate: DateTime(2026, 11, 25),
          paymentMethod: 'BANK',
          bankAmount: 250.0,
          amount: 250.0,
        ),
      ];
      store.paymentVouchers = [
        PaymentVoucherModel(
          id: 'pv-ui-1',
          voucherNumber: 'PV-2026-0001',
          supplierName: 'Seef Computer Importers',
          issueDate: DateTime(2026, 11, 25),
          paymentMethod: 'BANK',
          bankAmount: 180.0,
          amount: 180.0,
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

      await tester.tap(find.text('Delivery Notes (1)'));
      await tester.pumpAndSettle();
      expect(find.text('DN-2026-0001'), findsOneWidget);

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

      await tester.tap(find.text('Payment Vouchers (1)'));
      await tester.pumpAndSettle();
      expect(find.text('PV-2026-0001'), findsOneWidget);
      expect(find.text('Seef Computer Importers'), findsOneWidget);
    });
  });
}
