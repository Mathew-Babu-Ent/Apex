import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';
import 'package:frontend/main.dart';

void main() {
  testWidgets('Live Auth + Dashboard + Aligned Account Codes via MockClient', (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/releases/latest') {
        return http.Response(
          jsonEncode({
            'platform': 'windows',
            'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
            'updateAvailable': false,
            'mustUpdateNow': false,
            'release': null,
            'criticalPolicy': null,
          }),
          200,
        );
      }

      if (path == '/api/v1/auth/login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['email'], 'owner@apex.bh');
        expect(body['totpCode'], '654321');
        return http.Response(
          jsonEncode({
            'token': 'jwt.live.token',
            'user': {
              'id': 'u1',
              'email': 'owner@apex.bh',
              'fullName': 'Tariq Al-Mansoor',
              'isMfaEnabled': true,
              'tosAcceptedVersion': '1.2.2',
            },
            'company': {
              'id': 'c1',
              'name': 'Apex Live Coffee Co.',
              'legalName': 'Apex Live W.L.L.',
              'crNumber': '104820-1',
              'vatNumber': '200018471200002',
              'currency': 'BHD',
            },
            'roles': ['Owner'],
            'permissions': ['sales.create', 'sales.view', 'company.members'],
          }),
          200,
        );
      }

      if (path == '/api/v1/auth/company') {
        return http.Response(
          jsonEncode({
            'company': {
              'id': 'c1',
              'name': 'Apex Live Coffee Co.',
              'legalName': 'Apex Live W.L.L.',
              'crNumber': '104820-1',
              'vatNumber': '200018471200002',
              'currency': 'BHD',
            }
          }),
          200,
        );
      }

      if (path == '/api/v1/analytics/owner-dashboard') {
        return http.Response(
          jsonEncode({
            'dashboard': {
              'financialSummary': {
                'grossRevenue': 1250.500,
                'costOfGoodsSold': 400.000,
                'operatingExpenses': 150.000,
                'netProfit': 700.500,
                'netProfitMarginPercentage': 56.0,
              },
              'liquidity': {
                'cashOnHand': 320.000,
                'bankBalance': 4500.000,
                'pettyCash': 100.000,
                'totalCashLiquidity': 4920.000,
                'accountsReceivable': 220.000,
                'accountsPayable': 85.000,
              },
              'salesMetrics': {
                'salesCount': 14,
                'grossSales': 1250.500,
                'paymentBreakdown': {
                  'CASH': {'count': 4, 'total': 320.0},
                  'BENEFIT_PAY': {'count': 10, 'total': 930.5},
                },
              },
              'topSellingProducts': [],
            },
          }),
          200,
        );
      }

      if (path == '/api/v1/accounting/accounts') {
        return http.Response(
          jsonEncode({
            'accounts': [
              {'code': '1010', 'name': 'Cash on Hand', 'type': 'ASSET', 'normalBalance': 'DEBIT', 'balance': 320.0},
              {'code': '1030', 'name': 'Petty Cash', 'type': 'ASSET', 'normalBalance': 'DEBIT', 'balance': 100.0},
              {'code': '1200', 'name': 'Accounts Receivable', 'type': 'ASSET', 'normalBalance': 'DEBIT', 'balance': 220.0},
              {'code': '1300', 'name': 'Inventory Asset', 'type': 'ASSET', 'normalBalance': 'DEBIT', 'balance': 850.0},
              {'code': '2100', 'name': 'VAT Output Payable', 'type': 'LIABILITY', 'normalBalance': 'CREDIT', 'balance': 125.05},
              {'code': '2110', 'name': 'VAT Input Recoverable', 'type': 'ASSET', 'normalBalance': 'DEBIT', 'balance': 42.0},
            ],
          }),
          200,
        );
      }

      return http.Response('{}', 200);
    });

    final tokenStore = MemoryTokenStore();
    final apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockHttp);
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
    final apexStore = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: updateService,
    );

    await tester.pumpWidget(
      ApexApp(
        apiClient: apiClient,
        tokenStore: tokenStore,
        authService: authService,
        updateService: updateService,
        apexStore: apexStore,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Email Address *'), 'owner@apex.bh');
    await tester.enterText(find.widgetWithText(TextField, 'Password *'), 'MyStrongPass2026!');
    await tester.enterText(find.widgetWithText(TextField, '6-Digit TOTP Code (if MFA enabled)'), '654321');
    await tester.tap(find.text('Sign In to Apex Workspace'));
    await tester.pumpAndSettle();

    expect(authService.isAuthenticated, isTrue);
    expect(find.text('Tariq Al-Mansoor'), findsOneWidget);
    expect(apexStore.chartOfAccounts.any((a) => a.code == '2100'), isTrue);
    expect(apexStore.chartOfAccounts.any((a) => a.code == '1030'), isTrue);
  });

  testWidgets('Ed25519 Signed Critical Update: Grace Banner vs Day-3 Lock (Zero Mid-Shift Interruption)',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPair();
    final pubKey = await keyPair.extractPublicKey();
    final pubKeyBase64 = base64Encode(pubKey.bytes);

    DateTime serverUtc = DateTime.utc(2026, 11, 10, 12, 0);
    final deadlineUtc = DateTime.utc(2026, 11, 13, 12, 0); // +72 hours

    final manifestDraft = ReleaseManifestModel(
      platform: 'windows',
      version: '1.1.0',
      minRequiredVersion: '1.1.0',
      severity: 'CRITICAL',
      graceHours: 72,
      lockAfterUtc: deadlineUtc.toIso8601String(),
      downloadUrl: 'https://github.com/apex/releases/ApexSetup-1.1.0.exe',
      sha256: 'c' * 64,
      signature: '',
      releaseNotes: 'Mandatory ledger & security update.',
    );

    final sig = await algorithm.sign(utf8.encode(manifestDraft.toCanonicalPayload()), keyPair: keyPair);
    final signedJson = {
      ...manifestDraft.toJson(),
      'signature': base64Encode(sig.bytes),
    };

    // 1. Verify signature check rejects forged URLs
    final forgedManifest = ReleaseManifestModel.fromJson({
      ...signedJson,
      'downloadUrl': 'https://evil.example/payload.exe',
    });

    final mockHttp = MockClient((request) async {
      if (request.url.path == '/api/v1/releases/latest') {
        return http.Response(
          jsonEncode({
            'platform': 'windows',
            'serverTimeUtc': serverUtc.toIso8601String(),
            'updateAvailable': true,
            'mustUpdateNow': !serverUtc.isBefore(deadlineUtc),
            'criticalDeadlineUtc': deadlineUtc.toIso8601String(),
            'release': signedJson,
            'criticalPolicy': signedJson,
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final tokenStore = MemoryTokenStore();
    await tokenStore.saveToken('jwt.valid.cashier');
    await tokenStore.saveSessionJson(
      jsonEncode({
        'user': {'id': 'u2', 'email': 'cashier@apex.bh', 'fullName': 'Fatima Cashier', 'isMfaEnabled': false, 'tosAcceptedVersion': '1.2.2'},
        'company': {'id': 'c1', 'name': 'Apex Coffee', 'currency': 'BHD'},
        'roles': ['Cashier'],
        'permissions': ['sales.create', 'sales.view'],
      }),
    );

    final apiClient = ApiClient(
      baseUrl: 'http://localhost:3000',
      appVersion: '1.0.0',
      httpClient: mockHttp,
    );
    final authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
    final updateService = UpdateService(
      apiClient: apiClient,
      tokenStore: tokenStore,
      publicKeyOverride: pubKeyBase64,
    );
    final apexStore = ApexStore(
      apiClient: apiClient,
      authService: authService,
      updateService: updateService,
    );

    // Tampered manifest MUST be rejected by Ed25519 signature check
    expect(await updateService.verifyManifestSignature(forgedManifest), isFalse);

    // Day 0 of Grace Window: unlocked, banner visible inside AppShell
    await tester.pumpWidget(
      ApexApp(
        apiClient: apiClient,
        tokenStore: tokenStore,
        authService: authService,
        updateService: updateService,
        apexStore: apexStore,
      ),
    );
    await tester.pumpAndSettle();

    expect(updateService.isLockedAtBoundary, isFalse);
    expect(updateService.shouldShowUpdateBanner, isTrue);
    expect(find.textContaining('CRITICAL security update v1.1.0 required'), findsOneWidget);

    // Advance past Day-3 deadline while an ACTIVE POS SHIFT IS OPEN -> Zero mid-shift interruption!
    serverUtc = deadlineUtc.add(const Duration(minutes: 5));
    updateService.setActiveShiftState(true);
    await updateService.checkForUpdates();
    await tester.pumpAndSettle();

    expect(updateService.hasPendingLockAfterShift, isTrue);
    expect(updateService.isLockedAtBoundary, isFalse);
    expect(find.text('Critical Security Update Required'), findsNothing);
    expect(find.textContaining('finish your open POS shift'), findsOneWidget);

    // Once cashier closes the shift -> Boundary Lock activates immediately with Backup button!
    updateService.setActiveShiftState(false);
    await tester.pumpAndSettle();

    expect(updateService.isLockedAtBoundary, isTrue);
    expect(find.text('Critical Security Update Required'), findsOneWidget);
    expect(find.text('Export Offline JSON Backup'), findsOneWidget);
  });
}
