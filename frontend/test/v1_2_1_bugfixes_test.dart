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
}
