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
import 'package:frontend/modules/finance/coa_hierarchy_view.dart';
import 'package:frontend/modules/management/parties/party_form_dialog.dart';
import 'package:frontend/modules/management/parties/payables_screen.dart';
import 'package:frontend/modules/management/parties/receivables_screen.dart';

void main() {
  test('PartyModel, AccountHierarchyTreeModel, and AgingReportModel parse live backend contracts cleanly', () {
    final party = PartyModel.fromJson({
      'id': 'pty-1',
      'companyId': 'comp-1',
      'name': 'ABC Trading W.L.L.',
      'partyType': 'COMPANY',
      'crNumber': 'CR-123',
      'isCustomer': true,
      'isSupplier': true,
      'receivableBalance': 110.5,
      'payableBalance': 66.0,
      'customerLedger': {'id': 'pl-ar', 'partyId': 'pty-1', 'ledgerType': 'CUSTOMER', 'controlAccountId': 'acc-1200', 'code': 'AR-0001', 'name': 'ABC Trading (Receivable)', 'balance': 110.5},
      'supplierLedger': {'id': 'pl-ap', 'partyId': 'pty-1', 'ledgerType': 'SUPPLIER', 'controlAccountId': 'acc-2010', 'code': 'AP-0001', 'name': 'ABC Trading (Payable)', 'balance': 66.0},
    });
    expect(party.isCustomer, true);
    expect(party.isSupplier, true);
    expect(party.receivableBalance, 110.5);
    expect(party.payableBalance, 66.0);
    expect(party.customerLedger?.code, 'AR-0001');
    expect(party.supplierLedger?.code, 'AP-0001');

    final aging = AgingReportModel.fromJson({
      'reportType': 'RECEIVABLES_AGING',
      'asOfDate': '2026-12-03',
      'summary': {
        'buckets': {'current': 10.0, 'days1To30': 20.0, 'days31To60': 30.0, 'days61To90': 40.0, 'days91Plus': 50.0},
        'totalOutstanding': 150.0,
        'totalUnappliedCredits': 15.0,
        'netReceivablePosition': 135.0,
        'missingDueDateCount': 1,
      },
      'reconciliation': {
        'glControlCode': '1200',
        'glControlBalance': 135.0,
        'subledgerBalance': 135.0,
        'agingNetBalance': 135.0,
        'glVsSubledgerDifference': 0.0,
        'glVsAgingDifference': 0.0,
      },
      'parties': [],
    });
    expect(aging.summaryBuckets.days91Plus, 50.0);
    expect(aging.totalUnapplied, 15.0);
    expect(aging.netPosition, 135.0);
    expect(aging.missingDueDateCount, 1);
  });

  testWidgets('ReceivablesScreen, PayablesScreen, PartyFormDialog defaults, and CoaHierarchyView render without errors', (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final mockClient = MockClient((req) async {
      if (req.url.path.contains('/parties')) {
        return http.Response('{"parties":[]}', 200);
      }
      if (req.url.path.contains('/aging')) {
        return http.Response(
          '{"reportType":"RECEIVABLES_AGING","asOfDate":"2026-12-03","summary":{"buckets":{"current":0,"days1To30":0,"days31To60":0,"days61To90":0,"days91Plus":0},"totalOutstanding":0,"totalUnappliedCredits":0,"netReceivablePosition":0,"missingDueDateCount":0},"reconciliation":{"glControlCode":"1200","glControlBalance":0,"subledgerBalance":0,"agingNetBalance":0,"glVsSubledgerDifference":0,"glVsAgingDifference":0},"parties":[]}',
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final tokenStore = MemoryTokenStore();
    final api = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockClient);
    final auth = AuthService(apiClient: api, tokenStore: tokenStore);
    final update = UpdateService(apiClient: api, tokenStore: tokenStore);
    final store = ApexStore(apiClient: api, authService: auth, updateService: update);

    store.parties = [
      PartyModel(
        id: 'p1',
        name: 'Gulf Supply Co.',
        partyType: 'COMPANY',
        isCustomer: true,
        isSupplier: true,
        receivableBalance: 85.0,
        payableBalance: 42.0,
        customerLedger: PartyLedgerModel(
          id: 'l1',
          partyId: 'p1',
          ledgerType: 'CUSTOMER',
          controlAccountId: '1200',
          code: 'AR-0001',
          name: 'Gulf Supply Co. (Receivable)',
          balance: 85.0,
        ),
        supplierLedger: PartyLedgerModel(
          id: 'l2',
          partyId: 'p1',
          ledgerType: 'SUPPLIER',
          controlAccountId: '2010',
          code: 'AP-0001',
          name: 'Gulf Supply Co. (Payable)',
          balance: 42.0,
        ),
      ),
    ];

    Widget wrap(Widget child) => ApexScope(
          apiClient: api,
          authService: auth,
          apexStore: store,
          updateService: update,
          child: MaterialApp(home: Scaffold(body: child)),
        );

    // 1. Receivables screen
    await tester.pumpWidget(wrap(ReceivablesScreen(onNavigate: (_) {})));
    await tester.pump();
    expect(find.text('Receivables'), findsOneWidget);
    expect(find.text('Gulf Supply Co.'), findsOneWidget);
    expect(find.text('Receivables Aging'), findsOneWidget);

    // 2. Payables screen
    await tester.pumpWidget(wrap(PayablesScreen(onNavigate: (_) {})));
    await tester.pump();
    expect(find.text('Payables'), findsOneWidget);
    expect(find.text('Gulf Supply Co.'), findsOneWidget);
    expect(find.text('Payables Aging'), findsOneWidget);

    // 3. PartyFormDialog opened with defaultIsSupplier: true has Supplier checked by default
    await tester.pumpWidget(wrap(const PartyFormDialog(defaultIsCustomer: false, defaultIsSupplier: true)));
    await tester.pump();
    expect(find.text('Supplier Profile Settings'), findsOneWidget);
    expect(find.text('Customer Profile Settings'), findsNothing);

    // 4. CoaHierarchyView renders root & subgroup nodes cleanly
    final tree = AccountHierarchyTreeModel(
      groups: [
        AccountGroupNodeModel(
          id: 'g-assets',
          name: 'Assets',
          code: 'GRP-1000',
          rootType: 'ASSET',
          normalBalance: 'DEBIT',
          reportType: 'BALANCE_SHEET',
          balance: 185.0,
          isSystem: true,
          accounts: [
            AccountModel(code: '1200', name: 'Accounts Receivable', category: 'ASSET', normalBalance: 'DEBIT', currentBalance: 85.0, isSystem: true),
          ],
          partyLedgers: store.parties.first.customerLedger != null ? [store.parties.first.customerLedger!] : const [],
        ),
      ],
      reconciliation: const {'arControlBalance': 85.0, 'sumCustomerLedgers': 85.0, 'arDifference': 0.0, 'apControlBalance': 42.0, 'sumSupplierLedgers': 42.0, 'apDifference': 0.0},
    );
    await tester.pumpWidget(
      wrap(
        SingleChildScrollView(
          child: CoaHierarchyView(tree: tree, canManage: true, onSelectAccount: (_) {}, onRefresh: () {}),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Assets'), findsOneWidget);
    expect(find.text('Accounts Receivable'), findsOneWidget);
  });
}
