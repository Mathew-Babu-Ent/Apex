import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';
import 'package:frontend/core/utils/report_date_presets.dart';
import 'package:frontend/core/utils/report_export_helper.dart';
import 'package:frontend/modules/finance/reports/report_hierarchy_table.dart';
import 'package:frontend/modules/finance/reports/reports_screen.dart';

void main() {
  group('ReportDatePresets with non-January Financial Year', () {
    test('resolves This Financial Year and Previous Financial Year for April 1 start', () {
      final anchor = DateTime(2026, 2, 15); // Before April 1 -> inside FY 2025-04-01..2026-03-31
      final thisFy = ReportDatePresets.resolvePeriod(
        ReportPeriodPreset.thisFinancialYear,
        now: anchor,
        fyMonth: 4,
        fyDay: 1,
      );
      expect(ReportDatePresets.formatIso(thisFy.start), '2025-04-01');
      expect(ReportDatePresets.formatIso(thisFy.end), '2026-03-31');

      final prevFy = ReportDatePresets.resolvePeriod(
        ReportPeriodPreset.previousFinancialYear,
        now: anchor,
        fyMonth: 4,
        fyDay: 1,
      );
      expect(ReportDatePresets.formatIso(prevFy.start), '2024-04-01');
      expect(ReportDatePresets.formatIso(prevFy.end), '2025-03-31');

      final fyEnd = ReportDatePresets.resolveAsOf(
        ReportAsOfPreset.financialYearEnd,
        now: anchor,
        fyMonth: 4,
        fyDay: 1,
      );
      expect(ReportDatePresets.formatIso(fyEnd), '2026-03-31');
    });

    test('resolves Previous Period comparison cleanly for whole months', () {
      final oct = DateTimeRange(start: DateTime(2026, 10, 1), end: DateTime(2026, 10, 31));
      final prev = ReportDatePresets.resolveComparisonRange(
        ReportComparisonMode.previousPeriod,
        oct,
      )!;
      expect(ReportDatePresets.formatIso(prev.start), '2026-09-01');
      expect(ReportDatePresets.formatIso(prev.end), '2026-09-30');
    });
  });

  group('ReportExportHelper', () {
    test('builds valid CSV, XLSX, and PDF bytes preserving metadata and totals', () {
      const doc = ReportExportDocument(
        companyName: 'Saar Specialty W.L.L.',
        crNumber: '12345-1',
        vatNumber: '200012345600002',
        reportTitle: 'Profit & Loss',
        periodLabel: '1 Oct 2026 – 31 Oct 2026',
        subtitle: 'Accounting Basis: ACCRUAL',
        columns: [
          ReportExportColumn('Account'),
          ReportExportColumn('Amount (BHD)', isNumeric: true),
        ],
        rows: [
          ReportExportRow(labelAndValues: ['Operating Income', '500.000'], numericValues: [500.0], isGroup: true),
          ReportExportRow(labelAndValues: ['4010 - Sales Revenue', '500.000'], numericValues: [500.0], indentLevel: 1),
          ReportExportRow(labelAndValues: ['Net Profit', '500.000'], numericValues: [500.0], isGrandTotal: true),
        ],
      );

      final csv = ReportExportHelper.buildCsv(doc);
      expect(csv, contains('Saar Specialty W.L.L.'));
      expect(csv, contains('4010 - Sales Revenue'));
      expect(csv, contains('500.000'));

      final xlsx = ReportExportHelper.buildXlsx(doc);
      expect(xlsx.length, greaterThan(200));
      // ZIP/XLSX magic header 'PK'
      expect(xlsx[0], 0x50);
      expect(xlsx[1], 0x4B);

      final pdf = ReportExportHelper.buildPdf(doc);
      final pdfText = utf8.decode(pdf);
      expect(pdfText, startsWith('%PDF-1.4'));
      expect(pdfText, contains('PROFIT & LOSS'));
      expect(pdfText, contains('Net Profit'));
    });
  });

  group('ReportsScreen & ReportHierarchyTable Widgets', () {
    testWidgets('ReportsScreen landing shows exactly 3 reports and filters live with empty state', (tester) async {
      final tokenStore = MemoryTokenStore();
      final api = ApiClient(baseUrl: 'http://localhost:3000');
      final auth = AuthService(apiClient: api, tokenStore: tokenStore);
      final update = UpdateService(apiClient: api, tokenStore: tokenStore);
      final store = ApexStore(apiClient: api, authService: auth, updateService: update);

      await tester.pumpWidget(
        ApexScope(
          apiClient: api,
          authService: auth,
          updateService: update,
          apexStore: store,
          child: const MaterialApp(
            home: Scaffold(body: ReportsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Profit & Loss'), findsOneWidget);
      expect(find.text('Trial Balance'), findsOneWidget);
      expect(find.text('Balance Sheet'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Trial');
      await tester.pumpAndSettle();
      expect(find.text('Trial Balance'), findsOneWidget);
      expect(find.text('Profit & Loss'), findsNothing);
      expect(find.text('Balance Sheet'), findsNothing);

      await tester.enterText(find.byType(TextField), 'Nonexistent');
      await tester.pumpAndSettle();
      expect(find.textContaining('No reports match'), findsOneWidget);
    });

    testWidgets('ReportHierarchyTable expands/collapses groups and preserves totals on search', (tester) async {
      final roots = [
        {
          'id': 'grp-inc',
          'name': 'Operating Income',
          'code': '4000G',
          'amount': 350.0,
          'children': <Map<String, dynamic>>[],
          'accounts': [
            {'id': 'a1', 'code': '4010', 'name': 'Sales Revenue', 'amount': 250.0},
            {'id': 'a2', 'code': '4020', 'name': 'Service Revenue', 'amount': 100.0},
          ],
        },
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportHierarchyTable(
              rootNodes: roots,
              numericColumns: const [ReportTableColumnDef(label: 'Amount', width: 120)],
              cellBuilder: (n, _) => [(n['amount'] as num).toStringAsFixed(3)],
              searchQuery: 'Sales',
              summaryLines: const [
                ReportSummaryLine(label: 'Total Income', values: ['350.000'], isGrandTotal: true),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sales Revenue'), findsOneWidget);
      expect(find.text('Service Revenue'), findsNothing);
      // Underlying total remains 350.000 even when searching
      expect(find.text('350.000'), findsWidgets);
    });

    testWidgets('Trial Balance Date Range toggle mid-load does not freeze and discards stale AS_OF response', (tester) async {
      final asOfCompleter = Completer<http.Response>();
      final rangeCompleter = Completer<http.Response>();
      final mockClient = MockClient((req) async {
        if (req.url.path.endsWith('/trial-balance')) {
          if (req.url.queryParameters['mode'] == 'RANGE') {
            return rangeCompleter.future;
          }
          return asOfCompleter.future;
        }
        return http.Response('{}', 200);
      });

      final tokenStore = MemoryTokenStore();
      final api = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
      final auth = AuthService(apiClient: api, tokenStore: tokenStore);
      final update = UpdateService(apiClient: api, tokenStore: tokenStore);
      final store = ApexStore(apiClient: api, authService: auth, updateService: update);

      await tester.pumpWidget(
        ApexScope(
          apiClient: api,
          authService: auth,
          updateService: update,
          apexStore: store,
          child: const MaterialApp(
            home: Scaffold(body: ReportsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Trial Balance (starts loading AS_OF)
      final openButtons = find.text('Open Report');
      await tester.tap(openButtons.at(1));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      // Click Date Range mid-load
      await tester.tap(find.text('Date Range'));
      await tester.pump();

      // Complete RANGE first, then stale AS_OF later
      rangeCompleter.complete(
        http.Response(
          jsonEncode({
            'report': {
              'mode': 'RANGE',
              'isBalanced': true,
              'totalDebits': 100.0,
              'totalCredits': 100.0,
              'difference': 0.0,
              'openingTotalDebits': 0.0,
              'openingTotalCredits': 0.0,
              'periodTotalDebits': 100.0,
              'periodTotalCredits': 100.0,
              'hierarchy': [],
              'subledgerReconciliation': {},
            },
          }),
          200,
        ),
      );
      await tester.pump();

      asOfCompleter.complete(
        http.Response(
          jsonEncode({
            'report': {
              'mode': 'AS_OF',
              'isBalanced': true,
              'totalDebits': 999.0,
              'totalCredits': 999.0,
              'difference': 0.0,
              'hierarchy': [],
              'subledgerReconciliation': {},
            },
          }),
          200,
        ),
      );
      await tester.pumpAndSettle();

      // RANGE columns remain visible and stale 999.000 was ignored
      expect(find.text('Opening Dr'), findsOneWidget);
      expect(find.text('999.000'), findsNothing);
    });

    test('buildLocalPartyStatement matches Title-Case Posted status and computes running balance', () {
      final tokenStore = MemoryTokenStore();
      final api = ApiClient(baseUrl: 'http://localhost:3000');
      final auth = AuthService(apiClient: api, tokenStore: tokenStore);
      final update = UpdateService(apiClient: api, tokenStore: tokenStore);
      final store = ApexStore(apiClient: api, authService: auth, updateService: update);

      final party = PartyModel(
        id: 'pty-1',
        name: 'Al-Noor Retail W.L.L.',
        isCustomer: true,
        customerLedger: PartyLedgerModel(
          id: 'pl-1',
          partyId: 'pty-1',
          ledgerType: 'CUSTOMER',
          controlAccountId: 'acc-1200',
          code: 'AR-0001',
          name: 'Al-Noor Retail W.L.L. (Receivable)',
          balance: 110.0,
        ),
      );
      store.journalEntries = [
        JournalEntryModel.fromJson({
          'id': 'je-1',
          'entryNumber': 'JE-2026-0001',
          'transactionDate': '2026-12-01',
          'description': 'Tax Invoice INV-1',
          'status': 'POSTED', // fromJson normalizes to 'Posted'
          'lines': [
            {
              'accountCode': '1200',
              'accountName': 'Accounts Receivable',
              'debit': 110.0,
              'credit': 0.0,
              'partyId': 'pty-1',
              'partyLedgerId': 'pl-1',
            },
          ],
        }),
      ];

      final stmt = store.buildLocalPartyStatement(party, ledgerType: 'CUSTOMER');
      expect(stmt['totalDebit'], 110.0);
      expect(stmt['closingBalance'], 110.0);
      expect((stmt['transactions'] as List).length, 1);
    });
  });
}
