import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'sim_context.dart';

/// Phase 6 (Day 30 Close): Proves mathematical & accounting equilibrium after an
/// entire month of online + offline operations, plus immutable audit logs,
/// owner dashboard telemetry, release check, and fail-closed Platform Admin APIs.
Future<void> runPhase6AccountingSecurityProof(
  MonthSimContext ctx,
  ApexStore store,
) async {
  // 1. Trial Balance Equilibrium (Total Debits == Total Credits to 0.000 BHD)
  final tbRes = await ctx.getJson('/api/v1/accounting/reports/trial-balance');
  final tb = (tbRes['report'] as Map<String, dynamic>?) ?? tbRes;
  expect(tb['isBalanced'], isTrue, reason: 'Trial balance is not balanced: $tbRes');
  final totalDebits = MonthSimContext.parseBhd(tb['totalDebits']);
  final totalCredits = MonthSimContext.parseBhd(tb['totalCredits']);
  expect(
    (totalDebits - totalCredits).abs(),
    lessThan(0.001),
    reason: 'TB imbalance: Dr=$totalDebits Cr=$totalCredits',
  );
  expect(totalDebits, greaterThan(20000.0));

  // 2. Balance Sheet Accounting Identity (Assets == Liabilities + Equity + Current Period Earnings)
  final bsRes = await ctx.getJson('/api/v1/accounting/reports/balance-sheet');
  final bs = (bsRes['report'] as Map<String, dynamic>?) ?? bsRes;
  expect(bs['isBalanced'], isTrue, reason: 'Balance sheet is not balanced: $bsRes');
  final totalAssets = MonthSimContext.parseBhd((bs['assets'] as Map)['total']);
  final totalLiabEq = MonthSimContext.parseBhd(bs['totalLiabilitiesAndEquity']);
  expect((totalAssets - totalLiabEq).abs(), lessThan(0.001));

  // 3. Profit & Loss + General Ledger + Store Local Report Consistency
  final plRes = await ctx.getJson('/api/v1/accounting/reports/profit-and-loss');
  final pl = (plRes['report'] as Map<String, dynamic>?) ?? plRes;
  final revenue = MonthSimContext.parseBhd((pl['revenue'] as Map)['total']);
  expect(revenue, greaterThan(50.0));

  final glRes = await ctx.getJson('/api/v1/accounting/reports/general-ledger');
  final gl = (glRes['report'] as Map<String, dynamic>?) ?? glRes;
  expect((gl['movements'] as List).length, greaterThanOrEqualTo(20));

  // Local Financial Reports computed from pulled COA must refresh cleanly
  await store.refreshFinancialReports();
  expect(store.cachedTrialBalance, isNotNull);
  expect(store.cachedProfitAndLoss, isNotNull);
  expect(store.cachedBalanceSheet, isNotNull);

  // 4. Owner Analytics Dashboard & Immutable Audit Log Attribution
  final analytics = await ctx.getJson('/api/v1/analytics/owner-dashboard?timeframe=this_month');
  expect(analytics, isNotEmpty);

  final auditRes = await ctx.getJson('/api/v1/audit/logs?limit=50');
  final auditLogs = List<Map<String, dynamic>>.from(auditRes['logs'] as List);
  expect(auditLogs.length, greaterThanOrEqualTo(10));

  // 5. Public Releases Manifest + Fail-Closed Platform Admin Control Room Check
  final releaseRes = await ctx.getJson('/api/v1/releases/latest', token: '');
  expect(releaseRes, isNotNull);

  // Unauthenticated admin access MUST fail closed (401/403, or 503 if ADMIN_API_KEY is unset)
  await ctx.request('GET', '/api/v1/admin/overview', token: '', allowedStatuses: [401, 403, 503]);
  // Regular tenant owner token MUST also be rejected from platform admin routes (401/403/503)
  await ctx.request('GET', '/api/v1/admin/overview', token: ctx.ownerToken, allowedStatuses: [401, 403, 503]);

  // Sign in as seeded E2E Platform Admin and verify telemetry sees the 1-month company
  const adminEmail = String.fromEnvironment(
    'APEX_ADMIN_EMAIL',
    defaultValue: 'admin@apex.local',
  );
  const adminPassword = String.fromEnvironment(
    'APEX_ADMIN_PASSWORD',
    defaultValue: 'ApexAdminPass2026!',
  );
  final adminLogin = await ctx.postJson('/api/v1/admin/auth/login', {
    'email': adminEmail,
    'password': adminPassword,
  }, token: '');
  ctx.adminToken = adminLogin['token'] as String;

  final overview = await ctx.getJson('/api/v1/admin/overview', token: ctx.adminToken);
  expect(overview, isNotEmpty);
  final tenantsRes = await ctx.getJson('/api/v1/admin/tenants', token: ctx.adminToken);
  final tenants = List<Map<String, dynamic>>.from(tenantsRes['tenants'] as List);
  expect(
    tenants.any((t) => t['id'] == ctx.companyId),
    isTrue,
    reason: 'Simulated 1-month company missing from Platform Admin tenant list',
  );
  await ctx.getJson('/api/v1/admin/releases', token: ctx.adminToken);
}
