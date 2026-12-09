import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:frontend/core/config/app_config.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/main.dart';

import 'month_sim/checkpoint_manager.dart';
import 'month_sim/error_trap.dart';
import 'month_sim/forensic_recorder.dart';
import 'month_sim/phase1_company_rbac_onboarding.dart';
import 'month_sim/phase2_procurement_inventory.dart';
import 'month_sim/phase3_sales_pos_crm.dart';
import 'month_sim/phase4_finance_bank_rec.dart';
import 'month_sim/phase5_offline_sync_burst.dart';
import 'month_sim/phase6_accounting_security_proof.dart';
import 'month_sim/phase7_desktop_ui_benchmark.dart';
import 'month_sim/phase8_megalodon_ui_journeys.dart';
import 'month_sim/sim_context.dart';

/// Full 30-Day Company Simulation & Resumable Megalodon E2E Harness.
/// Supports:
/// - `--dart-define=MEGALODON_MODE=full|seed|resume`
/// - `--dart-define=MEGALODON_ONLY=phase5_offline_sync,phase6_accounting_proof,phase7_ui_benchmark,phase8_ui_journeys`
/// - `--dart-define=MEGALODON_ISOLATE_JOURNEYS=true|false`
/// - `--dart-define=APEX_TARGET=local|neon`
/// - `--dart-define=APEX_HEAVY_VOLUME=true|false`
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const mode = String.fromEnvironment('MEGALODON_MODE', defaultValue: 'full');
  const onlyRaw = String.fromEnvironment('MEGALODON_ONLY', defaultValue: '');
  const isolateJourneys = bool.fromEnvironment('MEGALODON_ISOLATE_JOURNEYS', defaultValue: false);
  const target = String.fromEnvironment('APEX_TARGET', defaultValue: 'local');
  const heavyVolume = bool.fromEnvironment('APEX_HEAVY_VOLUME', defaultValue: false);

  final onlySet = onlyRaw
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet();

  bool shouldRunJourney(String key) => onlySet.isEmpty || onlySet.contains(key);

  late Directory tempDir;
  late MonthSimContext simCtx;
  final errorTrap = ErrorTrap();
  final forensic = ForensicRecorder(errorTrap: errorTrap);
  final checkpoint = CheckpointManager();

  Future<void> resetLocalSqlite() async {
    await LocalDatabase.close();
    final dbFile = '${tempDir.path}${Platform.pathSeparator}apex_month_e2e.db';
    final f = File(dbFile);
    if (f.existsSync()) {
      f.deleteSync();
    }
    await LocalDatabase.init(dbFilePath: dbFile);
  }

  /// Boots `ApexApp` wrapped in [forensic.forensicBoundaryKey], signs in via UI,
  /// and hydrates `ApexStore` for resumed Phase 6–8 journeys.
  Future<ApexStore> bootAndSignInApexApp(
    WidgetTester tester,
    MonthSimContext ctx, {
    required TokenStore tokenStore,
    required ApiClient apiClient,
  }) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: forensic.forensicBoundaryKey,
        child: ApexApp(
          tokenStore: tokenStore,
          apiClient: apiClient,
        ),
      ),
    );

    await pumpUntilFound(tester, find.text('Sign In to Apex Workspace'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Email Address *'),
      ctx.ownerEmail,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password *'),
      ctx.ownerPassword,
    );
    await tester.tap(find.text('Sign In to Apex Workspace'));
    await tester.pump();

    await pumpUntilFound(tester, find.text('Dashboard'));
    await pumpUntilFound(tester, find.text('Inventory'));

    final shellContext = tester.element(find.text('Dashboard').first);
    final store = ApexScope.of(shellContext).apexStore;
    await store.refreshAll(backgroundIfCached: false);
    await store.syncEngine.pullNow();
    await store.hydrateFromLocalStorage(ctx.companyId);
    await tester.pumpAndSettle();
    return store;
  }

  setUpAll(() async {
    HttpOverrides.global = null;
    errorTrap.install();
    tempDir = await Directory.systemTemp.createTemp('apex_full_month_e2e_');
    await resetLocalSqlite();

    final ts = DateTime.now().millisecondsSinceEpoch;
    simCtx = MonthSimContext(
      apiUrl: AppConfig.apiBaseUrl,
      ownerEmail: 'month-owner-$ts@apex-roastery.bh',
      ownerPassword: 'ApexMonth!Pass2026',
      heavyVolume: heavyVolume,
    );
  });

  tearDownAll(() async {
    errorTrap.uninstall();
    await LocalDatabase.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  if (mode == 'seed' || mode == 'full') {
    testWidgets(
      'seed_phases_1_to_4: Company setup, procurement, POS/CRM, finance & Phase 4 checkpoint',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await forensic.runStep(
          'phase1_company_rbac_onboarding',
          ctx: simCtx,
          verifyOracle: false,
          body: () => runPhase1CompanyRbacOnboarding(simCtx),
        );
        await forensic.runStep(
          'phase2_procurement_inventory',
          ctx: simCtx,
          body: () => runPhase2ProcurementInventory(simCtx),
        );
        await forensic.runStep(
          'phase3_sales_pos_crm',
          ctx: simCtx,
          body: () => runPhase3SalesPosCrm(simCtx),
        );
        await forensic.runStep(
          'phase4_finance_bank_rec',
          ctx: simCtx,
          body: () => runPhase4FinanceBankRec(simCtx),
        );

        if (target == 'local') {
          await checkpoint.savePhase4Checkpoint(simCtx);
        }
      },
    );
  }

  if (mode == 'full' || mode == 'resume') {
    testWidgets(
      'phases_5_to_8: Offline SQLite sync, accounting proof, desktop UI benchmark & Megalodon journeys',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        Future<({TokenStore tokenStore, ApiClient apiClient})> prepareCleanRuntime({
          required bool restoreFromCheckpoint,
        }) async {
          if (restoreFromCheckpoint) {
            if (target != 'local') {
              throw TestFailure(
                'Checkpoint restore is only supported when APEX_TARGET=local.',
              );
            }
            await checkpoint.restorePhase4Checkpoint(simCtx);
            await resetLocalSqlite();
          }
          final tokenStore = MemoryTokenStore();
          await tokenStore.saveBaseUrl(simCtx.apiUrl);
          final apiClient = ApiClient(
            baseUrl: simCtx.apiUrl,
            httpClient: simCtx.tracer,
          );
          return (tokenStore: tokenStore, apiClient: apiClient);
        }

        ApexStore? activeStore;
        TokenStore? activeTokenStore;
        ApiClient? activeApiClient;

        Future<void> ensureAppBooted({required bool forceRestore}) async {
          if (activeStore != null && !forceRestore) return;
          if (activeStore != null) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 50));
          }
          final rt = await prepareCleanRuntime(
            restoreFromCheckpoint: forceRestore || mode == 'resume',
          );
          activeTokenStore = rt.tokenStore;
          activeApiClient = rt.apiClient;
          activeStore = await bootAndSignInApexApp(
            tester,
            simCtx,
            tokenStore: activeTokenStore!,
            apiClient: activeApiClient!,
          );
        }

        if (shouldRunJourney('phase5_offline_sync')) {
          final rt = await prepareCleanRuntime(
            restoreFromCheckpoint: mode == 'resume',
          );
          activeTokenStore = rt.tokenStore;
          activeApiClient = rt.apiClient;
          await forensic.runStep(
            'phase5_offline_sync',
            ctx: simCtx,
            tester: tester,
            checkLocalSqlite: true,
            body: () => runPhase5OfflineSyncBurst(
              tester,
              simCtx,
              tokenStore: activeTokenStore!,
              apiClient: activeApiClient!,
              forensicBoundaryKey: forensic.forensicBoundaryKey,
            ),
          );
          final shellContext = tester.element(find.text('Dashboard').first);
          activeStore = ApexScope.of(shellContext).apexStore;
        }

        if (shouldRunJourney('phase6_accounting_proof')) {
          await ensureAppBooted(forceRestore: isolateJourneys && activeStore != null);
          await forensic.runStep(
            'phase6_accounting_proof',
            ctx: simCtx,
            tester: tester,
            body: () => runPhase6AccountingSecurityProof(simCtx, activeStore!),
          );
        }

        if (shouldRunJourney('phase7_ui_benchmark')) {
          await ensureAppBooted(forceRestore: isolateJourneys && activeStore != null);
          await forensic.runStep(
            'phase7_ui_benchmark',
            ctx: simCtx,
            tester: tester,
            body: () => runPhase7DesktopUiBenchmark(
              tester,
              simCtx,
              apiClient: activeApiClient!,
              store: activeStore!,
            ),
          );
        }

        if (shouldRunJourney('phase8_ui_journeys')) {
          await ensureAppBooted(forceRestore: isolateJourneys && activeStore != null);
          await forensic.runStep(
            'phase8_ui_journeys',
            ctx: simCtx,
            tester: tester,
            body: () => runPhase8MegalodonUiJourneys(
              tester,
              simCtx,
              store: activeStore!,
            ),
          );
        }

        // Cleanly unmount widget tree so background timers/focus dispose before tearDownAll
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  }
}
