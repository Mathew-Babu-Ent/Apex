import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:integration_test/integration_test.dart';

import 'package:frontend/core/config/app_config.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/token_store.dart';

import 'month_sim/phase1_company_rbac_onboarding.dart';
import 'month_sim/phase2_procurement_inventory.dart';
import 'month_sim/phase3_sales_pos_crm.dart';
import 'month_sim/phase4_finance_bank_rec.dart';
import 'month_sim/phase5_offline_sync_burst.dart';
import 'month_sim/phase6_accounting_security_proof.dart';
import 'month_sim/phase7_desktop_ui_benchmark.dart';
import 'month_sim/phase8_megalodon_ui_journeys.dart';
import 'month_sim/sim_context.dart';

/// Full 30-Day Company Simulation & All-Feature Native Windows E2E Test.
/// Creates a fresh tenant, simulates 1 full operating month across every Apex
/// backend module, offline SQLite WAL sync outbox, Trial Balance/B/S proofs,
/// RBAC/tenant isolation checks, and all 16 Win32 desktop screens in Apex.exe.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MonthSimContext simCtx;

  const heavyVolume = bool.fromEnvironment('APEX_HEAVY_VOLUME', defaultValue: false);

  setUpAll(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('apex_full_month_e2e_');
    final dbFile = '${tempDir.path}${Platform.pathSeparator}apex_month_e2e.db';
    await LocalDatabase.close();
    await LocalDatabase.init(dbFilePath: dbFile);

    final ts = DateTime.now().millisecondsSinceEpoch;
    simCtx = MonthSimContext(
      apiUrl: AppConfig.apiBaseUrl,
      ownerEmail: 'month-owner-$ts@apex-roastery.bh',
      ownerPassword: 'ApexMonth!Pass2026',
      heavyVolume: heavyVolume,
    );
  });

  tearDownAll(() async {
    await LocalDatabase.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    '30-Day Full-Company Simulation: every feature, offline sync parity, BHD ledger equilibrium & zero-lag Win32 UI',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Phases 1–4: Simulate Days 1–24 through live Fastify + Postgres
      await runPhase1CompanyRbacOnboarding(simCtx);
      await runPhase2ProcurementInventory(simCtx);
      await runPhase3SalesPosCrm(simCtx);
      await runPhase4FinanceBankRec(simCtx);

      // Phase 5: Boot live Win32 ApexApp, sign in, disconnect network & run offline outbox burst + 24-entity sync
      final tokenStore = MemoryTokenStore();
      await tokenStore.saveBaseUrl(simCtx.apiUrl);
      final apiClient = ApiClient(baseUrl: simCtx.apiUrl, httpClient: IOClient());

      await runPhase5OfflineSyncBurst(
        tester,
        simCtx,
        tokenStore: tokenStore,
        apiClient: apiClient,
      );

      final shellContext = tester.element(find.text('Dashboard').first);
      final store = ApexScope.of(shellContext).apexStore;

      // Phase 6: Mathematical & Security Invariants (Trial Balance = 0.000, Balance Sheet = balanced, Admin telemetry)
      await runPhase6AccountingSecurityProof(simCtx, store);

      // Phase 7: Visit all 16 UI modules, sub-tabs, dialogs & verify 0-network tab switch latency & 0 overflows
      await runPhase7DesktopUiBenchmark(
        tester,
        simCtx,
        apiClient: apiClient,
        store: store,
      );

      // Phase 8 (Megalodon): Drive real UI forms, Dashboard non-zero KPIs, CoA/Ledger links,
      // Settings bank details, optional dueDate invoice create -> pay -> revert -> edit, and Customer 360 SOA.
      await runPhase8MegalodonUiJourneys(
        tester,
        simCtx,
        store: store,
      );

      // Cleanly unmount widget tree so background timers/focus dispose before tearDownAll
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );
}
