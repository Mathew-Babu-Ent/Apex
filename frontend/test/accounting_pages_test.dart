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
import 'package:frontend/modules/finance/accounts_screen.dart';
import 'package:frontend/modules/finance/banking_screen.dart';
import 'package:frontend/modules/finance/chart_of_accounts_screen.dart';
import 'package:frontend/modules/finance/financial_overview_screen.dart';
import 'package:frontend/modules/finance/journal_entries_screen.dart';

void main() {
  test('AccountModel and JournalEntryModel parse isSystem, transactionDate fallback, and editAudits', () {
    final acc = AccountModel.fromJson({
      'id': 'acc-uuid-1010',
      'code': '1010',
      'name': 'Cash in Hand',
      'category': 'ASSET',
      'normalBalance': 'DEBIT',
      'balance': 250.5,
      'isSystem': true,
      'isActive': true,
    });

    expect(acc.category, 'Asset');
    expect(acc.normalBalance, 'Debit');
    expect(acc.isSystem, true);
    expect(acc.currentBalance, 250.5);

    final je = JournalEntryModel.fromJson({
      'id': 'je-1',
      'entryNumber': 'JE-2026-0009',
      'transactionDate': '2026-11-10T00:00:00.000Z',
      'description': 'Manual test entry',
      'referenceType': 'MANUAL',
      'status': 'POSTED',
      'lines': [
        {'accountCode': '1010', 'accountName': 'Cash', 'debit': 50.0, 'credit': 0.0},
        {'accountCode': '3010', 'accountName': 'Capital', 'debit': 0.0, 'credit': 50.0},
      ],
      'editAudits': [
        {
          'editedBy': {'fullName': 'Zaid Auditor'},
          'timestamp': '2026-11-11T12:00:00.000Z',
          'reasonNote': 'Fixed typo',
        }
      ],
    });

    expect(je.date.year, 2026);
    expect(je.date.month, 11);
    expect(je.date.day, 10);
    expect(je.editHistory.length, 1);
    expect(je.editHistory.first.editedBy, 'Zaid Auditor');
    expect(je.editHistory.first.note, 'Fixed typo');
  });

  testWidgets('All 5 Finance/Accounting screens render cleanly without overflow or dropdown crashes', (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tokenStore = MemoryTokenStore();
    final mockHttp = MockClient((_) async => http.Response('{"report":{}}', 200));
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockHttp);
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
    final apexStore = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: updateService,
    );

    apexStore.chartOfAccounts = [
      AccountModel(id: 'a1', code: '1010', name: 'Cash in Hand', category: 'Asset', normalBalance: 'Debit', currentBalance: 120.0, isSystem: true),
      AccountModel(id: 'a2', code: '1020', name: 'Bank', category: 'Asset', normalBalance: 'Debit', currentBalance: 880.0, isSystem: true),
      AccountModel(id: 'a3', code: '3010', name: 'Owner Capital', category: 'Equity', normalBalance: 'Credit', currentBalance: 1000.0, isSystem: true),
    ];
    apexStore.journalEntries = [
      JournalEntryModel(
        id: 'j1',
        referenceNumber: 'JE-2026-0001',
        date: DateTime(2026, 11, 12),
        description: 'Opening capital transfer',
        sourceTransaction: 'TRANSFER',
        status: 'Posted',
        createdBy: 'Admin',
        lines: [
          JournalLineModel(accountCode: '1020', accountName: 'Bank', debit: 500.0, credit: 0),
          JournalLineModel(accountCode: '3010', accountName: 'Owner Capital', debit: 0, credit: 500.0),
        ],
      ),
    ];

    Widget wrap(Widget child) => MaterialApp(
          home: ApexScope(
            apiClient: apiClient,
            authService: authService,
            apexStore: apexStore,
            updateService: updateService,
            child: Scaffold(body: child),
          ),
        );

    for (final screen in [
      const FinancialOverviewScreen(),
      const ChartOfAccountsScreen(),
      const JournalEntriesScreen(),
      const AccountsLedgerScreen(),
      const BankingScreen(),
    ]) {
      await tester.pumpWidget(wrap(screen));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });
}
