import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:frontend/core/config/app_config.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/hardware_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';
import 'package:frontend/core/sync/sync_engine.dart';
import 'package:frontend/core/utils/bahrain_bank_presets.dart';
import 'package:frontend/core/utils/statement_pdf_helper.dart';
import 'package:frontend/core/utils/xlsx_export_helper.dart';
import 'package:frontend/core/widgets/apex_splash_screen.dart';
import 'package:frontend/core/widgets/date_range_filter_button.dart';
import 'package:frontend/core/widgets/terms_acceptance_modal.dart';

void main() {
  testWidgets('ApexSplashScreen centers core content in viewport and displays v1.2.1', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: ApexSplashScreen()));

    expect(find.text('v1.2.1 • Bahrain Commercial Suite'), findsOneWidget);
    expect(find.text('A P E X'), findsOneWidget);

    final titleCenter = tester.getCenter(find.text('A P E X'));
    expect(titleCenter.dx, closeTo(640.0, 20.0));
    expect(titleCenter.dy, greaterThan(250.0));
  });

  testWidgets('TermsAcceptanceModal displays unified v1.2.1 badge & AuthUserModel enforces v1.2.1', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    expect(AppConfig.defaultAppVersion, '1.2.1');
    expect(
      AuthUserModel(id: 'u1', email: 'a@b.com', fullName: 'A', tosAcceptedVersion: '1.0.0').hasAcceptedCurrentTerms,
      isFalse,
    );
    expect(
      AuthUserModel(id: 'u1', email: 'a@b.com', fullName: 'A', tosAcceptedVersion: '1.2.1').hasAcceptedCurrentTerms,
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

    expect(find.text('v1.2.1'), findsOneWidget);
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
      'user': {'id': 'u1', 'email': 'owner@apex.bh', 'fullName': 'Owner', 'tosAcceptedVersion': '1.2.1'},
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
}
