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
import 'package:frontend/modules/finance/banking_screen.dart';

void main() {
  sqfliteFfiInit();

  group('Phase 5 Bank Reconciliation Tests', () {
    test('BankReconciliationModel, SQLite persistence & A4 Reconciliation PDF builder work seamlessly', () async {
      final rec = BankReconciliationModel.fromJson({
        'id': 'br-1',
        'reconciliationNumber': 'BR-2026-0001',
        'bankAccount': {'id': 'acc-1020', 'code': '1020', 'name': 'NBB Corporate Bank'},
        'statementDate': '2026-11-25T00:00:00Z',
        'statementBalance': 374.5,
        'ledgerBalance': 374.5,
        'clearedBalance': 374.5,
        'difference': 0.0,
        'status': 'COMPLETED',
        'lines': [
          {
            'id': 'brl-1',
            'transactionDate': '2026-11-25T00:00:00Z',
            'reference': 'REF-101',
            'description': 'Customer Deposit',
            'amount': 500.0,
            'isMatched': true,
            'journalLine': {
              'id': 'jl-1',
              'journalEntry': {'entryNumber': 'JE-2026-0010'},
            },
          },
          {
            'id': 'brl-2',
            'transactionDate': '2026-11-25T00:00:00Z',
            'reference': 'REF-202',
            'description': 'POS Terminal Fee',
            'amount': -125.5,
            'isMatched': true,
            'journalLine': {
              'id': 'jl-2',
              'journalEntry': {'entryNumber': 'JE-2026-0011'},
            },
          },
        ],
      });

      expect(rec.reconciliationNumber, 'BR-2026-0001');
      expect(rec.displayStatus, 'Completed');
      expect(rec.lines.length, 2);
      expect(rec.lines.first.matchedEntryNumber, 'JE-2026-0010');

      final pdf = ReceiptPdfHelper.buildReconciliationPdf(
        companyName: 'Apex ERP WLL',
        crNumber: 'CR-99881',
        reconciliation: rec,
      );
      final pdfText = latin1.decode(pdf);
      expect(pdfText, startsWith('%PDF-1.4'));
      expect(pdfText, contains('BANK RECONCILIATION REPORT'));
      expect(pdfText, contains('BR-2026-0001'));
      expect(pdfText, contains('BHD 374.500'));

      await LocalDatabase.close();
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);
      await LocalRepository.saveBankReconciliations([rec], 'comp-test-p5');
      final loaded = await LocalRepository.loadBankReconciliations('comp-test-p5');
      expect(loaded.length, 1);
      expect(loaded.first.reconciliationNumber, 'BR-2026-0001');
      expect(loaded.first.lines.length, 2);
      await LocalDatabase.close();
    });

    testWidgets('BankingScreen renders Bank Reconciliation tab & sessions without overflow', (WidgetTester tester) async {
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
          'tosAcceptedVersion': '1.0.0',
        },
        'company': {'id': 'comp-1', 'name': 'Apex Test WLL', 'currency': 'BHD'},
        'roles': ['Owner'],
        'permissions': ['accounting.accounts.view', 'accounting.journal.post', 'accounting.transfers'],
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

      store.chartOfAccounts = [
        AccountModel(
          id: 'acc-1020',
          code: '1020',
          name: 'Bank',
          category: 'Asset',
          normalBalance: 'Debit',
          currentBalance: 374.5,
        ),
        AccountModel(
          id: 'acc-1010',
          code: '1010',
          name: 'Cash on Hand',
          category: 'Asset',
          normalBalance: 'Debit',
          currentBalance: 150.0,
        ),
      ];
      store.bankReconciliations = [
        BankReconciliationModel(
          id: 'br-ui-1',
          reconciliationNumber: 'BR-2026-0005',
          bankAccountId: 'acc-1020',
          bankAccountCode: '1020',
          bankAccountName: 'Bank',
          statementDate: DateTime(2026, 11, 25),
          statementBalance: 374.5,
          ledgerBalance: 374.5,
          difference: 0.0,
          status: 'COMPLETED',
          totalLines: 2,
          matchedLines: 2,
        ),
      ];

      await tester.pumpWidget(
        ApexScope(
          apiClient: apiClient,
          authService: authService,
          apexStore: store,
          updateService: updateService,
          hardwareService: HardwareService(tokenStore: tokenStore),
          child: const MaterialApp(home: Scaffold(body: BankingScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Bank Reconciliation'));
      await tester.pumpAndSettle();

      expect(find.text('Bank Reconciliation Sessions (1)'), findsOneWidget);
      expect(find.text('BR-2026-0005'), findsOneWidget);
      expect(find.text('New Reconciliation'), findsOneWidget);
    });
  });
}
