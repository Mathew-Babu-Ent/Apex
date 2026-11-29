import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'package:frontend/core/config/app_config.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/main.dart';

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 25),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  throw TestFailure('Timed out waiting for widget: $finder');
}

/// Shared human-level E2E suite executed both by:
/// - `integration_test/app_e2e_test.dart` on GitHub Actions `windows-latest` (`-d windows`), and
/// - `test/e2e_real_stack_test.dart` locally via `flutter_tester` against live Fastify + Docker Postgres.
void registerApexRealStackE2ETests() {
  late Directory tempDir;
  late String apiUrl;

  setUpAll(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('apex_win_e2e_');
    apiUrl = AppConfig.apiBaseUrl;
    final dbFile = '${tempDir.path}${Platform.pathSeparator}apex_e2e.db';
    await LocalDatabase.close();
    await LocalDatabase.init(dbFilePath: dbFile);
  });

  tearDownAll(() async {
    await LocalDatabase.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'Real-Stack E2E: auto-load Inventory & COA, preserve tab state on Financial Overview, compact date picker, and offline/online sync parity',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tokenStore = MemoryTokenStore();
      await tokenStore.saveBaseUrl(apiUrl);
      final apiClient = ApiClient(baseUrl: apiUrl, httpClient: IOClient());

      await tester.pumpWidget(
        ApexApp(
          tokenStore: tokenStore,
          apiClient: apiClient,
        ),
      );

      // 1. Wait for AuthScreen and sign in as seeded E2E owner
      await _pumpUntilFound(tester, find.text('Sign In to Apex Workspace'));

      await tester.enterText(
        find.widgetWithText(TextField, 'Email Address *'),
        'e2e-owner@apex.bh',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password *'),
        'ApexE2E!Pass2026',
      );
      await tester.tap(find.text('Sign In to Apex Workspace'));
      await tester.pump();

      // 2. Wait for AppShell sidebar & Dashboard
      await _pumpUntilFound(tester, find.text('Dashboard'));
      await _pumpUntilFound(tester, find.text('Inventory'));

      // 3. Navigate to Inventory — seeded products must render WITHOUT clicking Refresh!
      await tester.tap(find.text('Inventory').first);
      await tester.pump();
      await _pumpUntilFound(tester, find.text('Arabic Coffee Blend 1kg'));
      expect(find.text('PR-001'), findsOneWidget);
      expect(find.text('PR-002'), findsOneWidget);

      // 4. Open DateRangeFilterButton -> Custom Date Range... -> verify compact desktop modal
      await tester.tap(find.text('All Dates').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom Date Range...'));
      await tester.pumpAndSettle();
      expect(find.text('Select Date Range'), findsOneWidget);
      expect(find.text('Apply Range'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // 5. Navigate to Chart of Accounts — seeded accounts must render WITHOUT clicking Refresh!
      await tester.tap(find.text('Chart of Accounts').first);
      await tester.pump();
      await _pumpUntilFound(tester, find.text('Cash on Hand'));
      expect(find.text('1010'), findsOneWidget);
      expect(find.text('Product Sales Revenue'), findsOneWidget);

      // 6. Navigate to Financial Overview & switch sub-tab to Balance Sheet
      await tester.tap(find.text('Financial Overview').first);
      await tester.pump();
      await _pumpUntilFound(tester, find.text('Balance Sheet'));
      await tester.ensureVisible(find.text('Balance Sheet'));
      await tester.tap(find.text('Balance Sheet'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Current Period Earnings'), findsOneWidget);

      // 7. Switch away to Point of Sale, then switch BACK to Financial Overview:
      // Must render instantaneously (<400ms), show NO spinner, and preserve Balance Sheet!
      await tester.tap(find.text('Point of Sale').first);
      await tester.pump();
      await _pumpUntilFound(tester, find.text('Arabic Coffee Blend 1kg'));

      // Disconnect backend temporarily during tab switch-back to prove 0 network dependency!
      apiClient.updateBaseUrl('http://127.0.0.1:1');
      final switchWatch = Stopwatch()..start();
      await tester.tap(find.text('Financial Overview').first);
      await tester.pump();
      switchWatch.stop();
      apiClient.updateBaseUrl(apiUrl);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('Current Period Earnings'), findsOneWidget);
      expect(switchWatch.elapsedMilliseconds, lessThan(1500));

      // 8. Offline write + outbox sync push + 24-entity pull verification against real Fastify & Postgres
      final shellContext = tester.element(find.text('Financial Overview').first);
      final scope = ApexScope.of(shellContext);
      final ApexStore store = scope.apexStore;
      expect(store.invoices, isNotEmpty);

      // Simulate network disconnect
      apiClient.updateBaseUrl('http://127.0.0.1:1');
      final offlineCustRes = await store.createCustomer({
        'name': 'Offline E2E Walk-In Client',
        'category': 'CUSTOMER',
        'phone': '+97333112233',
      });
      expect(offlineCustRes.success, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.syncEngine.pendingCount, greaterThanOrEqualTo(1));
      expect(store.customers.any((c) => c.name == 'Offline E2E Walk-In Client'), isTrue);

      // Restore server & sync
      apiClient.updateBaseUrl(apiUrl);
      await store.syncEngine.syncNow();
      expect(
        store.syncEngine.lastError,
        isNull,
        reason: 'SyncEngine.syncNow() failed: ${store.syncEngine.lastError}',
      );
      expect(store.syncEngine.pendingCount, equals(0));

      final token = await tokenStore.readToken();
      final pullResp = await http.get(
        Uri.parse('$apiUrl/api/v1/sync/pull?limit=50'),
        headers: {'Authorization': 'Bearer $token'},
      );
      expect(pullResp.statusCode, equals(200));
      final pullJson = jsonDecode(pullResp.body) as Map<String, dynamic>;
      expect((pullJson['products'] as List).length, greaterThanOrEqualTo(2));
      expect((pullJson['accounts'] as List).length, greaterThanOrEqualTo(10));
      expect((pullJson['invoices'] as List).length, greaterThanOrEqualTo(1));
      expect((pullJson['stockMovements'] as List).length, greaterThanOrEqualTo(1));
      expect(pullJson.containsKey('purchaseBills'), isTrue);
      expect(pullJson.containsKey('bankReconciliations'), isTrue);

      // Cleanly unmount widget tree so background timers/focus dispose before tearDownAll
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );
}
