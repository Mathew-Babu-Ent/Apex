import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'sim_context.dart';

/// Phase 7 (Day 30 Executive Walk & Lag Benchmark): Drives the real native
/// Win32 Desktop UI across all 16 AppShell modules, exercises key sub-tabs and
/// dialogs with a fully populated 1-month database, verifies zero overflows,
/// and proves 0-network instantaneous tab switch-back latency.
Future<void> runPhase7DesktopUiBenchmark(
  WidgetTester tester,
  MonthSimContext ctx, {
  required ApiClient apiClient,
  required ApexStore store,
}) async {
  // Refresh full workspace once after all backend & offline writes settled
  await store.refreshAll(backgroundIfCached: false);
  await tester.pumpAndSettle();
  assertNoFlutterErrors(tester, 'initial workspace refresh');

  Future<void> visitSidebarModule(String label, {String? expectText}) async {
    final target = find.text(label).first;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    if (expectText != null) {
      await pumpUntilFound(tester, find.textContaining(expectText));
    }
    assertNoFlutterErrors(tester, 'sidebar visit: $label');
  }

  // 1. Dashboard + Notification Center Bell Popover
  await visitSidebarModule('Dashboard', expectText: 'Dashboard');
  final bell = find.byTooltip('Notifications');
  if (bell.evaluate().isNotEmpty) {
    await tester.tap(bell.first);
    await tester.pumpAndSettle();
    expect(find.text('Notifications'), findsOneWidget);
    assertNoFlutterErrors(tester, 'notifications dialog');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  }

  // 2. Point of Sale (verify populated catalog right near top of product grid)
  await visitSidebarModule('Point of Sale', expectText: 'Artisan Butter Croissant');

  // 3. Invoices & Smart Views (All Invoices -> Estimates -> Delivery Notes -> Credit Notes -> Receipt Vouchers)
  await visitSidebarModule('Invoices');
  for (final view in ['Estimates', 'Delivery Notes', 'Credit Notes', 'Receipt Vouchers', 'All Invoices']) {
    final smartBtn = find.byTooltip('Scroll mouse wheel or click to switch view');
    if (smartBtn.evaluate().isNotEmpty) {
      await tester.tap(smartBtn.first);
      await tester.pumpAndSettle();
      final menuOption = find.text(view);
      if (menuOption.evaluate().isNotEmpty) {
        await tester.tap(menuOption.last);
        await tester.pumpAndSettle();
      }
    }
    assertNoFlutterErrors(tester, 'invoicing smart view: $view');
  }

  // 4. Purchases & Sub-Views (Purchase Orders / Vendor Credits / Payment Vouchers / Bills)
  await visitSidebarModule('Purchases');
  for (final prefix in ['Purchase Orders', 'Vendor Credits', 'Payment Vouchers', 'Purchase Bills']) {
    final chip = find.textContaining(prefix);
    if (chip.evaluate().isNotEmpty) {
      await tester.tap(chip.first);
      await tester.pumpAndSettle();
      assertNoFlutterErrors(tester, 'purchases tab: $prefix');
    }
  }

  // 5. Expenses & Recurring Commitments
  await visitSidebarModule('Expenses');

  // 6. Inventory + Compact Desktop Date Range Picker Dialog + Stock Movements Tab
  await visitSidebarModule('Inventory', expectText: 'Artisan Butter Croissant');
  final allDatesFinder = find.text('All Dates');
  if (allDatesFinder.evaluate().isNotEmpty) {
    await tester.tap(allDatesFinder.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom Date Range...'));
    await tester.pumpAndSettle();
    expect(find.text('Select Date Range'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    assertNoFlutterErrors(tester, 'compact date range dialog');
  }
  final movTab = find.textContaining('Stock Movement History');
  if (movTab.evaluate().isNotEmpty) {
    await tester.tap(movTab.first);
    await tester.pumpAndSettle();
    assertNoFlutterErrors(tester, 'inventory stock movements tab');
  }

  // 7. Customers & Customer Tabs
  await visitSidebarModule('Customers', expectText: 'Bahrain Bay Towers');
  final custTabs = find.textContaining('Customer Tabs');
  if (custTabs.evaluate().isNotEmpty) {
    await tester.tap(custTabs.first);
    await tester.pumpAndSettle();
    assertNoFlutterErrors(tester, 'customer tabs view');
  }

  // 8. Financial Overview (P&L -> Balance Sheet -> Trial Balance)
  await visitSidebarModule('Financial Overview', expectText: 'Balance Sheet');
  await tester.ensureVisible(find.text('Balance Sheet'));
  await tester.tap(find.text('Balance Sheet'));
  await tester.pumpAndSettle();
  expect(find.textContaining('Current Period Earnings'), findsOneWidget);
  assertNoFlutterErrors(tester, 'financial overview balance sheet');

  await tester.ensureVisible(find.text('Trial Balance'));
  await tester.tap(find.text('Trial Balance'));
  await tester.pumpAndSettle();
  assertNoFlutterErrors(tester, 'financial overview trial balance');

  // Switch back to Balance Sheet so switch-back test verifies exact sub-tab preservation!
  await tester.ensureVisible(find.text('Balance Sheet'));
  await tester.tap(find.text('Balance Sheet'));
  await tester.pumpAndSettle();

  // 9. Chart of Accounts, Journal Entries, Accounts & Ledgers, Banking & Cash (+ Bank Reconciliation tab)
  await visitSidebarModule('Chart of Accounts', expectText: 'Cash on Hand');
  await visitSidebarModule('Journal Entries');
  await visitSidebarModule('Accounts & Ledgers');
  await visitSidebarModule('Banking & Cash');
  final brTab = find.text('Bank Reconciliation');
  if (brTab.evaluate().isNotEmpty) {
    await tester.ensureVisible(brTab.first);
    await tester.tap(brTab.first);
    await tester.pumpAndSettle();
    assertNoFlutterErrors(tester, 'banking bank reconciliation tab');
  }

  // 10. Management Modules (Members, Roles & Perms, Activity Logs)
  await visitSidebarModule('Members', expectText: 'Tariq Al-Khalifa');
  await visitSidebarModule('Roles & Perms', expectText: 'Shift Lead');
  await visitSidebarModule('Activity Logs');

  // 11. Settings Module + All 5 Settings Sub-Tabs + Virtual Hardware Simulator
  final settingsBtn = find.byTooltip('Settings & Manual');
  await tester.tap(settingsBtn.first);
  await tester.pumpAndSettle();
  assertNoFlutterErrors(tester, 'settings screen');

  for (final tabName in [
    'Company Settings',
    'Invoice Settings',
    'Terminal & Hardware',
    'Operating Manual',
    'User Profile',
  ]) {
    final tabFinder = find.text(tabName);
    if (tabFinder.evaluate().isNotEmpty) {
      await tester.tap(tabFinder.first);
      await tester.pumpAndSettle();
      assertNoFlutterErrors(tester, 'settings tab: $tabName');
    }
  }

  // --- Zero-Network Lag & Switch-Back Latency Benchmark ---
  // Disconnect backend completely and verify switching among heavy populated tabs
  // completes almost instantaneously with ZERO spinners and preserved state!
  apiClient.updateBaseUrl('http://127.0.0.1:1');
  final benchWatch = Stopwatch()..start();
  for (final tab in ['Dashboard', 'Inventory', 'Chart of Accounts', 'Financial Overview']) {
    await tester.tap(find.text(tab).first);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    assertNoFlutterErrors(tester, 'zero-network switch-back: $tab');
  }
  benchWatch.stop();
  apiClient.updateBaseUrl(ctx.apiUrl);
  debugPrint('⚡ Phase 7 zero-network 4-tab switch benchmark: ${benchWatch.elapsedMilliseconds}ms');

  expect(find.textContaining('Current Period Earnings'), findsOneWidget);
  expect(
    benchWatch.elapsedMilliseconds,
    lessThan(4000),
    reason: 'Zero-network populated tab switches took too long: ${benchWatch.elapsedMilliseconds}ms',
  );
}
