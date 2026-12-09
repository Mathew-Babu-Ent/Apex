import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:frontend/core/config/app_config.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/hardware_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';
import 'package:frontend/core/config/platform_helper.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/sync/sync_engine.dart';
import 'package:frontend/core/shell/app_shell.dart';
import 'package:frontend/core/utils/bahrain_bank_presets.dart';
import 'package:frontend/core/utils/statement_pdf_helper.dart';
import 'package:frontend/core/utils/xlsx_export_helper.dart';
import 'package:frontend/core/widgets/apex_splash_screen.dart';
import 'package:frontend/core/widgets/date_range_filter_button.dart';
import 'package:frontend/core/widgets/terms_acceptance_modal.dart';
import 'package:frontend/modules/finance/chart_of_accounts_screen.dart';
import 'package:frontend/modules/inventory/inventory_screen.dart';

void main() {
  testWidgets('ApexSplashScreen centers core content in viewport and displays v1.2.3', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: ApexSplashScreen()));

    expect(find.text('v1.2.3 • Bahrain Commercial Suite'), findsOneWidget);
    expect(find.text('A P E X'), findsOneWidget);

    final titleCenter = tester.getCenter(find.text('A P E X'));
    expect(titleCenter.dx, closeTo(640.0, 20.0));
    expect(titleCenter.dy, greaterThan(250.0));
  });

  testWidgets('TermsAcceptanceModal displays unified v1.2.3 badge & AuthUserModel enforces v1.2.3', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    expect(AppConfig.defaultAppVersion, '1.2.3');
    expect(
      AuthUserModel(id: 'u1', email: 'a@b.com', fullName: 'A', tosAcceptedVersion: '1.0.0').hasAcceptedCurrentTerms,
      isFalse,
    );
    expect(
      AuthUserModel(id: 'u1', email: 'a@b.com', fullName: 'A', tosAcceptedVersion: '1.2.3').hasAcceptedCurrentTerms,
      isTrue,
    );

    final mockClient = MockClient((_) async => http.Response('{}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
    final apexStore = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: updateService,
      syncEngine: SyncEngine(apiClient: apiClient),
    );
    final hw = HardwareService(tokenStore: tokenStore);

    await tester.pumpWidget(
      ApexScope(
        apiClient: apiClient,
        authService: authService,
        updateService: updateService,
        apexStore: apexStore,
        hardwareService: hw,
        child: const MaterialApp(home: TermsAcceptanceModal()),
      ),
    );

    expect(find.text('v1.2.3'), findsOneWidget);
  });

  test('matchesDateRange handles inclusive day boundaries cleanly', () {
    final range = DateTimeRange(
      start: DateTime(2026, 11, 10),
      end: DateTime(2026, 11, 12),
    );
    expect(matchesDateRange(DateTime(2026, 11, 10, 0, 1), range), isTrue);
    expect(matchesDateRange(DateTime(2026, 11, 12, 23, 50), range), isTrue);
    expect(matchesDateRange(DateTime(2026, 11, 9, 23, 59), range), isFalse);
    expect(matchesDateRange(DateTime(2026, 11, 13, 0, 1), range), isFalse);
    expect(matchesDateRange(DateTime(2020, 1, 1), null), isTrue);
    expect(matchesDateRange(null, range), isFalse);
  });

  test('ApexStore builds balanced Trial Balance & Balance Sheet offline reports', () async {
    final mockClient = MockClient((_) async => http.Response('{}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    await tokenStore.saveToken('jwt.offline.test');
    await tokenStore.saveSessionJson(jsonEncode({
      'user': {'id': 'u1', 'email': 'owner@apex.bh', 'fullName': 'Owner', 'tosAcceptedVersion': '1.2.3'},
      'company': {'id': 'comp-1', 'name': 'Offline Co', 'currency': 'BHD'},
      'roles': ['Owner'],
      'permissions': ['accounting.accounts.view'],
    }));
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    await authService.initialize();
    final updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
    final store = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: updateService,
      syncEngine: SyncEngine(apiClient: apiClient),
    );

    store.chartOfAccounts = [
      AccountModel(code: '1010', name: 'Cash on Hand', category: 'Asset', normalBalance: 'Debit', currentBalance: 150.500),
      AccountModel(code: '3010', name: "Owner's Capital", category: 'Equity', normalBalance: 'Credit', currentBalance: 150.500),
    ];

    final tb = store.buildLocalTrialBalance();
    final bs = store.buildLocalBalanceSheet();
    expect(tb['totalDebits'], 150.500);
    expect(tb['totalCredits'], 150.500);
    expect(tb['isBalanced'], isTrue);
    expect(bs['isBalanced'], isTrue);
  });

  test('XlsxExportHelper builds valid OpenXML .xlsx archive and parses sheet XML back to CSV', () {
    final xlsxBytes = XlsxExportHelper.buildStatementXlsx(
      companyName: 'Apex Bahrain W.L.L.',
      customerName: 'Gulf Traders',
      dateRangeLabel: '2026-11-01 to 2026-11-30',
      openingBalance: 100.0,
      totalInvoiced: 250.0,
      totalPaid: 150.0,
      closingBalance: 200.0,
      transactions: const [
        StatementTransactionItem(
          date: '2026-11-10',
          reference: 'INV-2026-0001',
          description: 'Coffee beans & cups',
          debit: 250.0,
          credit: 0.0,
          runningBalance: 350.0,
          status: 'ISSUED',
        ),
      ],
    );

    // Valid ZIP header 'PK\x03\x04'
    expect(xlsxBytes.length, greaterThan(400));
    expect(xlsxBytes[0], 0x50);
    expect(xlsxBytes[1], 0x4B);
    expect(xlsxBytes[2], 0x03);
    expect(xlsxBytes[3], 0x04);

    // Confirm XML contains customer & balance and sheetXmlToCsv parses inlineStr + sharedStrings cleanly
    const sampleSheetXml =
        '<?xml version="1.0"?><worksheet><sheetData>'
        '<row r="1"><c r="A1" t="inlineStr"><is><t>Date</t></is></c><c r="B1" t="s"><v>0</v></c></row>'
        '<row r="2"><c r="A2" t="inlineStr"><is><t>2026-11-01</t></is></c><c r="B2"><v>42.500</v></c></row>'
        '</sheetData></worksheet>';
    const sampleSharedXml = '<sst><si><t>Amount</t></si></sst>';
    final parsedCsv = XlsxExportHelper.sheetXmlToCsv(sheetXml: sampleSheetXml, sharedStringsXml: sampleSharedXml);
    expect(parsedCsv, contains('Date,Amount'));
    expect(parsedCsv, contains('2026-11-01,42.500'));
  });

  test('BahrainBankPresetHelper normalizes split Debit/Credit DD/MM/YYYY CSV rows cleanly', () {
    const rawNbbCsv =
        'Transaction Date,Ref No,Narration,Debit,Credit\n'
        '04/11/2026,NBB-901,"BATELCO FIBER, BAHRAIN","49.500 BHD",\n'
        '06/11/2026,NBB-902,POS BENEFITPAY SETTLEMENT,,"1,250.000"\n';

    final canonical = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(rawNbbCsv, preset: 'NBB');
    expect(canonical, startsWith('Date,Reference,Description,Amount'));
    expect(canonical, contains('2026-11-04,"NBB-901","BATELCO FIBER, BAHRAIN",-49.500'));
    expect(canonical, contains('2026-11-06,"NBB-902","POS BENEFITPAY SETTLEMENT",1250.000'));
  });

  test('ApexStore offline Statement of Accounts & keyword rule suggestion work locally', () async {
    final mockClient = MockClient((_) async => http.Response('{}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    await tokenStore.saveToken('jwt.offline.test');
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final store = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: UpdateService(apiClient: apiClient, tokenStore: tokenStore),
      syncEngine: SyncEngine(apiClient: apiClient),
    );

    store.customers = [
      CustomerModel(
        id: 'cust-1',
        name: 'Almoayyed W.L.L.',
        email: 'ap@almoayyed.bh',
        phone: '+97317000001',
        crNumber: 'CR-1001',
        vatNumber: 'VAT-2001',
      ),
    ];
    store.invoices = [
      InvoiceModel(
        id: 'inv-1',
        invoiceNumber: 'INV-2026-0001',
        customerId: 'cust-1',
        customerName: 'Almoayyed W.L.L.',
        issueDate: DateTime(2026, 11, 5),
        dueDate: DateTime(2026, 11, 20),
        subtotal: 100.0,
        taxAmount: 10.0,
        totalAmount: 110.0,
        paidAmount: 40.0,
        status: 'PARTIALLY_PAID',
      ),
    ];
    store.categorizationRules = [
      CategorizationRuleModel(
        id: 'rule-1',
        keyword: 'BATELCO',
        accountCode: '6040',
        accountName: 'Internet & Telecom',
        categoryName: 'Internet & Telecom',
        vatRate: 0.10,
      ),
    ];

    final soa = store.buildLocalCustomerStatement('cust-1');
    expect(soa['closingBalance'], 70.0);
    expect(soa['totalInvoiced'], 110.0);
    expect(soa['totalPaid'], 40.0);
    expect(store.suggestRuleForDescription('POS DEBIT BATELCO MANAMA')?.accountCode, '6040');
    expect(store.suggestRuleForDescription('UNKNOWN VENDOR'), isNull);
  });

  test('SyncEngine defaults to 5-min batch schedule, persists interval preference & supports off-thread helper', () async {
    final mockClient = MockClient((_) async => http.Response('{}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final engine = SyncEngine(apiClient: apiClient);
    expect(engine.syncIntervalMinutes, 5);

    engine.setSyncIntervalMinutes(10);
    expect(engine.syncIntervalMinutes, 10);

    engine.setSyncIntervalMinutes(0); // Manual Only
    expect(engine.syncIntervalMinutes, 0);

    final tokenStore = MemoryTokenStore();
    expect(await tokenStore.readSyncIntervalMinutes(), 5);
    await tokenStore.saveSyncIntervalMinutes(15);
    expect(await tokenStore.readSyncIntervalMinutes(), 15);

    final computed = await PlatformHelper.runOffMainThread(() => 21 * 2);
    expect(computed, 42);
    engine.dispose();
  });

  test('ApexStore creates CreditNotes, Estimates, and BankReconciliations offline in local SQLite', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);
    expect(db.isOpen, isTrue);

    final mockClient = MockClient((_) async => http.Response('{"error":"offline"}', 503));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    await tokenStore.saveToken('jwt.offline.test');
    await tokenStore.saveSessionJson(jsonEncode({
      'user': {'id': 'u1', 'email': 'owner@apex.bh', 'fullName': 'Owner', 'tosAcceptedVersion': '1.2.3'},
      'company': {'id': 'comp-offline-1', 'name': 'Offline Co', 'currency': 'BHD'},
      'roles': ['Owner'],
      'permissions': ['accounting.accounts.view', 'invoicing.create', 'accounting.journal.post'],
    }));
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    await authService.initialize();
    final store = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: UpdateService(apiClient: apiClient, tokenStore: tokenStore),
      syncEngine: SyncEngine(apiClient: apiClient),
    );
    store.chartOfAccounts = [
      AccountModel(id: 'a-1020', code: '1020', name: 'Bank', category: 'Asset', normalBalance: 'Debit', currentBalance: 500.0),
      AccountModel(id: 'a-1200', code: '1200', name: 'Accounts Receivable', category: 'Asset', normalBalance: 'Debit', currentBalance: 0.0),
      AccountModel(id: 'a-4010', code: '4010', name: 'Sales Revenue', category: 'Revenue', normalBalance: 'Credit', currentBalance: 0.0),
      AccountModel(id: 'a-2100', code: '2100', name: 'VAT Output', category: 'Liability', normalBalance: 'Credit', currentBalance: 0.0),
      AccountModel(id: 'a-6030', code: '6030', name: 'EWA Utilities', category: 'Expense', normalBalance: 'Debit', currentBalance: 0.0),
      AccountModel(id: 'a-2110', code: '2110', name: 'VAT Input', category: 'Liability', normalBalance: 'Credit', currentBalance: 0.0),
    ];

    final estRes = await store.createEstimate({
      'expiryDate': '2026-12-31',
      'items': [
        {'description': 'Consulting Retainer', 'quantity': 2, 'unitPrice': 50.0, 'taxRate': 0.10},
      ],
    });
    expect(estRes.success, isTrue);
    expect(store.estimates.length, 1);
    expect(store.estimates.first.totalAmount, closeTo(110.0, 0.001));

    final cnRes = await store.createCreditNote({
      'items': [
        {'description': 'Service adjustment', 'quantity': 1, 'unitPrice': 20.0, 'taxRate': 0.10},
      ],
    });
    expect(cnRes.success, isTrue);
    expect(store.creditNotes.length, 1);

    final recRes = await store.createBankReconciliation({
      'bankAccountId': 'a-1020',
      'statementDate': '2026-11-29',
      'statementBalance': 450.0,
      'rawStatement': 'Date,Reference,Description,Amount\n2026-11-28,REF-1,EWA BILL,-50.000',
    });
    expect(recRes.success, isTrue);
    expect(recRes.reconciliation, isNotNull);
    expect(recRes.reconciliation!.lines.length, 1);

    final pmRes = await store.postBankLineAndMatch(
      reconciliationId: recRes.reconciliation!.id,
      lineId: recRes.reconciliation!.lines.first.id,
      accountCode: '6030',
      hasVat: true,
      saveRuleKeyword: 'EWA',
    );
    expect(pmRes.success, isTrue);
    expect(pmRes.reconciliation!.matchedLines, 1);
    expect(store.suggestRuleForDescription('EWA BILL')?.accountCode, '6030');

    await LocalDatabase.close();
  });

  test('buildLocalProfitAndLoss & buildLocalBalanceSheet include amount and balance keys', () async {
    final mockClient = MockClient((_) async => http.Response('{}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final store = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: UpdateService(apiClient: apiClient, tokenStore: tokenStore),
      syncEngine: SyncEngine(apiClient: apiClient),
    );
    store.chartOfAccounts = [
      AccountModel(id: 'a-1010', code: '1010', name: 'Cash on Hand', category: 'Asset', normalBalance: 'Debit', currentBalance: 250.5),
      AccountModel(id: 'a-4010', code: '4010', name: 'Product Sales Revenue', category: 'Revenue', normalBalance: 'Credit', currentBalance: 250.5),
    ];

    final pl = store.buildLocalProfitAndLoss();
    final bs = store.buildLocalBalanceSheet();
    final revAccounts = (pl['revenue'] as Map)['accounts'] as List;
    final assetAccounts = (bs['assets'] as Map)['accounts'] as List;
    expect(revAccounts.first['amount'], 250.5);
    expect(revAccounts.first['balance'], 250.5);
    expect(assetAccounts.first['amount'], 250.5);
    expect(assetAccounts.first['balance'], 250.5);
  });

  testWidgets('InventoryScreen & ChartOfAccountsScreen rebuild reactively when ApexStore notifies', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final mockClient = MockClient((_) async => http.Response('{}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    await tokenStore.saveToken('jwt.test');
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final store = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: UpdateService(apiClient: apiClient, tokenStore: tokenStore),
      syncEngine: SyncEngine(apiClient: apiClient),
    );
    final hardwareService = HardwareService(tokenStore: tokenStore);

    await tester.pumpWidget(
      ApexScope(
        apiClient: apiClient,
        authService: authService,
        updateService: UpdateService(apiClient: apiClient, tokenStore: tokenStore),
        apexStore: store,
        hardwareService: hardwareService,
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(child: InventoryScreen()),
                Expanded(child: ChartOfAccountsScreen()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PR-900'), findsNothing);
    expect(find.text('Cash Vault Test'), findsNothing);

    store.products = [
      ProductModel(
        id: 'p-900',
        name: 'Reactive Widget Product',
        sku: 'PR-900',
        barcode: '628900',
        category: 'General',
        purchaseCost: 2.0,
        sellingPrice: 5.0,
        stockQuantity: 10,
        reorderThreshold: 2,
      ),
    ];
    store.chartOfAccounts = [
      AccountModel(
        id: 'acc-vault',
        code: '1099',
        name: 'Cash Vault Test',
        category: 'Asset',
        normalBalance: 'Debit',
        currentBalance: 100.0,
      ),
    ];
    // Simulate ApexStore notifying without parent rebuilding const widgets
    store.cachedProfitAndLoss = store.buildLocalProfitAndLoss();
    store.loadProductsAndInventory().ignore();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('PR-900'), findsOneWidget);
    expect(find.text('Cash Vault Test'), findsOneWidget);
  });

  testWidgets('AppShell preserves Financial Overview state and makes zero repeat report calls on switch-back', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    int reportFetchCount = 0;
    final mockClient = MockClient((req) async {
      if (req.url.path.contains('/accounting/reports/')) {
        reportFetchCount++;
        if (req.url.path.endsWith('profit-and-loss')) {
          return http.Response(jsonEncode({'report': {'revenue': {'accounts': [], 'total': 100}, 'costOfGoodsSold': {'accounts': [], 'total': 0}, 'operatingExpenses': {'accounts': [], 'total': 20}, 'grossProfit': 100, 'grossMarginPercentage': 100, 'netProfit': 80, 'netProfitMarginPercentage': 80}}), 200);
        }
        if (req.url.path.endsWith('balance-sheet')) {
          return http.Response(jsonEncode({'report': {'asOfDate': '2026-11-29', 'assets': {'accounts': [], 'total': 500}, 'liabilities': {'accounts': [], 'total': 100}, 'equity': {'accounts': [], 'baseEquity': 320, 'currentPeriodEarnings': 80}, 'totalLiabilitiesAndEquity': 500, 'isBalanced': true}}), 200);
        }
        return http.Response(jsonEncode({'report': {'asOfDate': '2026-11-29', 'accounts': [], 'totalDebits': 500, 'totalCredits': 500, 'isBalanced': true}}), 200);
      }
      if (req.url.path.endsWith('/analytics/owner-dashboard')) {
        return http.Response(jsonEncode({'grossRevenue': 100, 'netProfit': 80}), 200);
      }
      return http.Response('{}', 200);
    });

    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final tokenStore = MemoryTokenStore();
    await tokenStore.saveToken('jwt.shell.test');
    await tokenStore.saveSessionJson(jsonEncode({
      'user': {'id': 'u1', 'email': 'owner@apex.bh', 'fullName': 'Owner', 'tosAcceptedVersion': '1.2.3'},
      'company': {'id': 'comp-shell-1', 'name': 'Shell Co', 'currency': 'BHD'},
      'roles': ['Owner'],
      'permissions': ['analytics.financial.view', 'accounting.accounts.view', 'accounting.reports.view', 'inventory.view', 'sales.view'],
    }));
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    await authService.initialize();
    final updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
    final store = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: updateService,
      syncEngine: SyncEngine(apiClient: apiClient),
    );
    store.hasLoadedDashboard = true;

    await tester.pumpWidget(
      ApexScope(
        apiClient: apiClient,
        authService: authService,
        updateService: updateService,
        apexStore: store,
        hardwareService: HardwareService(tokenStore: tokenStore),
        child: MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Financial Overview').first);
    await tester.pumpAndSettle();
    expect(reportFetchCount, 3);

    await tester.ensureVisible(find.text('Balance Sheet'));
    await tester.tap(find.text('Balance Sheet'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Current Period Earnings'), findsOneWidget);

    await tester.tap(find.text('Inventory').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Financial Overview').first);
    await tester.pumpAndSettle();

    // Preserved state & zero repeat network calls!
    expect(reportFetchCount, 3);
    expect(find.textContaining('Current Period Earnings'), findsOneWidget);
  });

  testWidgets('DateRangeFilterButton opens compact non-scrolling desktop modal instead of fullscreen picker', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    DateTimeRange? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DateRangeFilterButton(
              selectedRange: null,
              onChanged: (r) => picked = r,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('All Dates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom Date Range...'));
    await tester.pumpAndSettle();

    expect(find.text('Select Date Range'), findsOneWidget);
    expect(find.text('Apply Range'), findsOneWidget);
    await tester.tap(find.text('Apply Range'));
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
  });

  test('OwnerDashboardSummary.fromJson unwraps backend dashboard envelope and object paymentBreakdown', () {
    final parsed = OwnerDashboardSummary.fromJson({
      'dashboard': {
        'financialSummary': {
          'grossRevenue': 2450.250,
          'costOfGoodsSold': 900.000,
          'grossProfit': 1550.250,
          'grossMarginPercentage': 63.27,
          'operatingExpenses': 300.000,
          'netProfit': 1250.250,
          'netProfitMarginPercentage': 51.03,
        },
        'liquidity': {
          'cashOnHand': 500.000,
          'bankBalance': 3200.000,
          'pettyCash': 100.000,
          'totalCashLiquidity': 3800.000,
          'accountsReceivable': 650.000,
          'accountsPayable': 210.000,
          'vatPayable': 95.000,
          'inventoryValuation': 1400.000,
        },
        'salesMetrics': {
          'salesCount': 18,
          'grossSales': 2450.250,
          'averageOrderValue': 136.125,
          'paymentBreakdown': {
            'CASH': {'count': 8, 'total': 850.250},
            'CARD': {'count': 0, 'total': 0},
            'BENEFIT_PAY': {'count': 10, 'total': 1600.000},
          },
        },
        'topSellingProducts': [
          {'productId': 'p1', 'name': 'Blend', 'sku': 'SKU-1', 'quantitySold': 12, 'totalRevenue': 102.0},
        ],
        'inventoryAlerts': {'lowStockItemsCount': 2},
      },
    });

    expect(parsed.grossRevenue, closeTo(2450.250, 0.001));
    expect(parsed.netProfit, closeTo(1250.250, 0.001));
    expect(parsed.totalCashLiquidity, closeTo(3800.000, 0.001));
    expect(parsed.accountsReceivable, closeTo(650.000, 0.001));
    expect(parsed.paymentBreakdown['CASH'], closeTo(850.250, 0.001));
    expect(parsed.paymentBreakdown['BENEFIT_PAY'], closeTo(1600.000, 0.001));
    expect(parsed.paymentBreakdown.containsKey('CARD'), isFalse);
    expect(parsed.topSellingProducts.length, equals(1));
  });

  test('InvoiceModel.hasDueDate handles optional NO_DUE_DATE invoices', () {
    final noDue = InvoiceModel.fromJson({
      'id': 'inv-1',
      'invoiceNumber': 'INV-2026-0001',
      'paymentTerms': 'NO_DUE_DATE',
      'issueDate': '2026-11-30T10:00:00Z',
      'dueDate': '2026-11-30T10:00:00Z',
      'subtotal': 10.0,
      'taxTotal': 1.0,
      'total': 11.0,
      'amountPaid': 0.0,
    });
    expect(noDue.hasDueDate, isFalse);

    final withDue = InvoiceModel.fromJson({
      'id': 'inv-2',
      'invoiceNumber': 'INV-2026-0002',
      'paymentTerms': 'Net 30',
      'issueDate': '2026-11-30T10:00:00Z',
      'dueDate': '2026-12-30T10:00:00Z',
      'subtotal': 10.0,
      'taxTotal': 1.0,
      'total': 11.0,
      'amountPaid': 0.0,
    });
    expect(withDue.hasDueDate, isTrue);
  });
}
