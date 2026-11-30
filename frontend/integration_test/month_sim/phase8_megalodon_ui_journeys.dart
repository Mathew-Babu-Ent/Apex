import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/utils/statement_pdf_helper.dart';
import 'package:frontend/core/utils/xlsx_export_helper.dart';
import 'sim_context.dart';

/// Phase 8 (Megalodon Real-UI Verification):
/// Drives real human UI forms, modal dialogs, cross-module links, search/date
/// filters, invoice revert/edit workflows, and live reactive UI updates without
/// pressing manual Refresh buttons.
Future<void> runPhase8MegalodonUiJourneys(
  WidgetTester tester,
  MonthSimContext ctx, {
  required ApexStore store,
}) async {
  // 1. Dashboard Real Backend Wrapper & Non-Zero KPIs
  await tester.tap(find.text('Dashboard').first);
  await tester.pumpAndSettle();
  await store.loadDashboard(timeframe: 'this_month');
  await tester.pumpAndSettle();

  expect(
    store.dashboardSummary.grossRevenue,
    greaterThan(0.0),
    reason: 'Dashboard grossRevenue parsed as 0 — check { dashboard } envelope unwrap.',
  );
  expect(
    store.dashboardSummary.totalCashLiquidity,
    greaterThan(0.0),
    reason: 'Dashboard totalCashLiquidity parsed as 0.',
  );
  expect(
    store.dashboardSummary.paymentBreakdown,
    isNotEmpty,
    reason: 'Dashboard paymentBreakdown is empty — check {count, total} map parsing.',
  );

  // Tap the Chart dropdown specifically (skipping Card title 'Financial Summary' at .first)
  final chartDropdown = find.byType(DropdownButton<String>).last;
  await tester.ensureVisible(chartDropdown);
  await tester.tap(chartDropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Payment Method Mix').last);
  await tester.pumpAndSettle();
  expect(find.text('No completed POS sales yet in this period.'), findsNothing);
  assertNoFlutterErrors(tester, 'megalodon dashboard payment mix');

  final switchBackDropdown = find.byType(DropdownButton<String>).last;
  await tester.ensureVisible(switchBackDropdown);
  await tester.tap(switchBackDropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Financial Summary').last);
  await tester.pumpAndSettle();

  // 2. Chart of Accounts Cross-Module Links (+ Manual Journal Entry & Transaction #)
  await tester.tap(find.text('Chart of Accounts').first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Cash on Hand'));
  await tester.ensureVisible(find.text('Cash on Hand').first);
  await tester.tap(find.text('Cash on Hand').first);
  await tester.pumpAndSettle();

  // Clicking + Manual Journal Entry must navigate to Journal Entries, NOT Dashboard
  final manualJeBtn = find.text('+ Manual Journal Entry');
  expect(manualJeBtn, findsOneWidget);
  await tester.ensureVisible(manualJeBtn);
  await tester.tap(manualJeBtn);
  await tester.pumpAndSettle();
  expect(
    find.text('Journal Entries & Ledgers'),
    findsOneWidget,
    reason: '+ Manual Journal Entry navigated to wrong screen instead of Journal Entries.',
  );
  assertNoFlutterErrors(tester, 'megalodon coa + manual journal entry link');

  // Return to Chart of Accounts and tap a JE-* transaction # link
  await tester.tap(find.text('Chart of Accounts').first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Cash on Hand'));
  await tester.ensureVisible(find.text('Cash on Hand').first);
  await tester.tap(find.text('Cash on Hand').first);
  await tester.pumpAndSettle();
  final jeRefFinder = find.textContaining('JE-').first;
  await tester.ensureVisible(jeRefFinder);
  await tester.tap(jeRefFinder);
  await tester.pumpAndSettle();
  expect(
    find.text('Journal Entries & Ledgers'),
    findsOneWidget,
    reason: 'Transaction # deep-link in Chart of Accounts landed on wrong screen.',
  );

  // 3. Accounts & Ledgers: Search + Date Filter + Inspect/Edit Journal Entry & Open Invoice link
  await tester.tap(find.text('Accounts & Ledgers').first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('General Ledgers & Accounts'));
  await tester.tap(find.text('Cash on Hand').first);
  await tester.pumpAndSettle();

  await tester.tap(find.text('This Month').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('All Time').first);
  await tester.pumpAndSettle();

  final ledgerJeFinder = find.textContaining('JE-');
  if (ledgerJeFinder.evaluate().isNotEmpty) {
    await tester.ensureVisible(ledgerJeFinder.first);
    await tester.tap(ledgerJeFinder.first);
    await tester.pumpAndSettle();
    expect(find.text('Close'), findsOneWidget);
    expect(find.text('Edit Journal Entry'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  }

  // Really edit a non-reversed Journal Entry from Accounts & Ledgers and verify live save
  final editJeIconFinder = find.byTooltip('Edit Journal Entry');
  if (editJeIconFinder.evaluate().isNotEmpty) {
    await tester.ensureVisible(editJeIconFinder.first);
    await tester.tap(editJeIconFinder.first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Edit Journal Entry -'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Entry Description *'),
      'Megalodon Updated Cash Journal',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Revision Audit Reason * (min 3 chars, recorded in audit history)'),
      'Verified live UI journal audit',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save & Record Audit Log'));
    await tester.tap(find.text('Save & Record Audit Log'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Edit Journal Entry -'),
      findsNothing,
      reason: 'EditJournalEntryModal stayed open after tapping Save & Record Audit Log.',
    );
    await pumpUntilFound(tester, find.textContaining('with audit revision'));
    expect(
      store.journalEntries.any((j) => j.description == 'Megalodon Updated Cash Journal'),
      isTrue,
      reason: 'Updated description missing from store.journalEntries after reload; top5=${store.journalEntries.take(5).map((e) => "${e.referenceNumber}:${e.description}").toList()}',
    );
    await pumpUntilFound(tester, find.textContaining('Megalodon Updated Cash Journal'));
  }

  // Open an invoice-linked journal inside Ledgers and test Open Invoice -> Invoicing
  await tester.tap(find.text('Accounts & Ledgers').first);
  await tester.pumpAndSettle();
  final arCard = find.text('Accounts Receivable');
  if (arCard.evaluate().isNotEmpty) {
    await tester.tap(arCard.first);
    await tester.pumpAndSettle();
    final invBadge = find.text('Invoice');
    if (invBadge.evaluate().isNotEmpty) {
      await tester.ensureVisible(invBadge.first);
      await tester.tap(invBadge.first);
      await tester.pumpAndSettle();
      final openInvBtn = find.textContaining('Open Invoice ');
      if (openInvBtn.evaluate().isNotEmpty) {
        await tester.tap(openInvBtn.first);
        await tester.pumpAndSettle();
        expect(
          find.text('All Invoices'),
          findsOneWidget,
          reason: 'Open Invoice button from Ledger navigated away from Invoices.',
        );
      }
    }
  }

  // 4. Settings Bank Details + Real UI Invoice Create (Optional Due Date) + Pay + Revert + Full Edit
  ScaffoldMessenger.of(tester.element(find.text('Dashboard').first)).clearSnackBars();
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byTooltip('Settings & Manual').first);
  await tester.tap(find.byTooltip('Settings & Manual').first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Invoice Settings'));
  await tester.tap(find.text('Invoice Settings').first);
  await tester.pumpAndSettle();

  final bankField = find.widgetWithText(TextField, 'Bank Name *');
  await tester.ensureVisible(bankField);
  await tester.enterText(bankField, 'Megalodon Bank Bahrain');
  final ibanField = find.widgetWithText(TextField, 'IBAN Number *');
  await tester.ensureVisible(ibanField);
  await tester.enterText(ibanField, 'BH99MEGA00001234567890');
  final saveBankBtn = find.text('Save Invoice & Bank Settings');
  await tester.ensureVisible(saveBankBtn);
  await tester.tap(saveBankBtn);
  await tester.pumpAndSettle();
  await pumpUntilFound(
    tester,
    find.textContaining('Invoice & bank wire settings saved'),
  );

  // Navigate to Invoices and create an invoice through real UI
  await tester.tap(find.text('Invoices').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Create Invoice').first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Create New Tax Invoice'));

  // Optional due date should default to unchecked ("Optional (Not Set)") and inherit company Bank Name
  expect(find.text('Optional (Not Set)'), findsOneWidget);
  expect(find.text('Megalodon Bank Bahrain'), findsWidgets);

  final descFields = find.widgetWithText(TextField, 'Item description or service rendered');
  await tester.ensureVisible(descFields.first);
  await tester.enterText(descFields.first, 'Megalodon UI Smoke Service');
  final priceFields = find.widgetWithText(TextField, '0.000');
  if (priceFields.evaluate().isNotEmpty) {
    await tester.ensureVisible(priceFields.first);
    await tester.enterText(priceFields.first, '40.000');
  }
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.text('Issue Invoice'));
  await tester.tap(find.text('Issue Invoice'));
  await tester.pumpAndSettle();
  expect(
    find.text('Create New Tax Invoice'),
    findsNothing,
    reason: 'Create New Tax Invoice modal stayed open after tapping Issue Invoice.',
  );

  // Verify the table immediately auto-updated without pressing manual Refresh!
  await pumpUntilFound(tester, find.text('—'), timeout: const Duration(seconds: 25));
  expect(
    store.invoices.any((i) => !i.hasDueDate && i.notes.contains('Megalodon Bank Bahrain')),
    isTrue,
    reason: 'Created invoice must persist NO_DUE_DATE and company bank wire settings.',
  );
  assertNoFlutterErrors(tester, 'megalodon UI create invoice');

  // Record payment on the top invoice row -> becomes Paid -> Revert Paid -> Full Edit
  final payBtn = find.byTooltip('Record Payment').first;
  await tester.ensureVisible(payBtn);
  await tester.tap(payBtn);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Confirm Payment'));
  await tester.pumpAndSettle();

  await pumpUntilFound(tester, find.byTooltip('Revert Paid Invoice to Unpaid'));
  await tester.tap(find.byTooltip('Revert Paid Invoice to Unpaid').first);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ElevatedButton, 'Revert to Unpaid'));
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('reverted to Unpaid'));

  // Open Edit Invoice on the reopened invoice and edit subject + order #
  await tester.tap(find.byTooltip('Edit Invoice Lines & Details').first);
  await tester.pumpAndSettle();
  expect(find.textContaining('Edit Invoice:'), findsOneWidget);
  await tester.enterText(find.widgetWithText(TextField, 'Subject / Project Title'), 'Megalodon Edited Scope');
  await tester.enterText(find.widgetWithText(TextField, 'Order # / PO Reference'), 'PO-MEGA-99');
  await tester.tap(find.text('Save Changes & Re-Balance'));
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('Invoice updated and ledger balanced'));
  expect(store.invoices.any((i) => i.subject == 'Megalodon Edited Scope' && i.orderNumber == 'PO-MEGA-99'), isTrue);

  // Cancel the edited invoice via real UI dialog & confirm gapless Cancelled status
  await tester.tap(find.byTooltip('Cancel Invoice (Preserve Sequential #)').first);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.widgetWithText(TextField, 'Cancellation Reason (Optional)'),
    'Megalodon cancellation test',
  );
  await tester.tap(find.text('Confirm Cancellation'));
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('Cancelled'));
  expect(
    store.invoices.any((i) => i.subject == 'Megalodon Edited Scope' && i.status == 'Cancelled'),
    isTrue,
  );
  assertNoFlutterErrors(tester, 'megalodon cancel invoice');

  // 5. Real UI POS Checkout Workflow
  final salesBeforePos = store.posSales.length;
  await tester.tap(find.text('Point of Sale').first);
  await tester.pumpAndSettle();
  final posProduct = store.products.firstWhere((p) => p.stockQuantity >= 2);
  await pumpUntilFound(tester, find.text(posProduct.name));
  await tester.ensureVisible(find.text(posProduct.name).first);
  await tester.tap(find.text(posProduct.name).first);
  await tester.pumpAndSettle();
  final proceedBtn = find.textContaining('Proceed to Payment');
  await pumpUntilFound(tester, proceedBtn);
  await tester.ensureVisible(proceedBtn.first);
  await tester.tap(proceedBtn.first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Cash'));
  await tester.tap(find.text('Cash').last);
  await tester.pumpAndSettle();
  final confirmReceiptBtn = find.text('Confirm & Print Receipt');
  await pumpUntilFound(tester, confirmReceiptBtn);
  await tester.ensureVisible(confirmReceiptBtn.first);
  await tester.tap(confirmReceiptBtn.first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Point of Sale'));
  expect(
    store.posSales.length,
    greaterThan(salesBeforePos),
    reason: 'POS UI checkout must append sale live without Refresh.',
  );
  assertNoFlutterErrors(tester, 'megalodon real UI POS checkout');

  // 6. Real UI Inventory Product & Opening Stock Creation
  final company = ApexScope.of(tester.element(find.text('Dashboard').first)).authService.currentCompany;
  final skuPrefix = company?.skuPrefix ?? 'PR';
  await tester.tap(find.text('Inventory').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Log Stock Movement').first);
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.text('Create Product & Post Ledger'));
  await tester.enterText(find.widgetWithText(TextField, 'Product Name *'), 'Megalodon Thermal Paper');
  await tester.enterText(find.widgetWithText(TextField, 'SKU Code *'), '$skuPrefix-901');
  await tester.enterText(find.widgetWithText(TextField, 'Opening Stock Qty *'), '12');
  await tester.enterText(find.widgetWithText(TextField, 'Buy Cost / Unit (BHD) *'), '1.500');
  await tester.enterText(find.widgetWithText(TextField, 'Selling Price (BHD) *'), '3.000');
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Create Product & Post Ledger'));
  await tester.tap(find.text('Create Product & Post Ledger'));
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('Megalodon Thermal Paper'));
  assertNoFlutterErrors(tester, 'megalodon real UI inventory product');

  // 7. Real UI Expense Posting Workflow
  await tester.tap(find.text('Expenses').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Record Direct Expense').first);
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'Expense Description *'), 'Megalodon Fiber Internet');
  await tester.enterText(find.widgetWithText(TextField, 'Amount (BHD) *'), '18.500');
  await tester.pumpAndSettle();
  await tester.tap(find.text('Post Operating Expense'));
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('Megalodon Fiber Internet'));
  assertNoFlutterErrors(tester, 'megalodon real UI expense');

  // 8. Real UI Purchase Bill Creation Workflow
  await tester.tap(find.text('Purchases').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Record Purchase Bill').first);
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'Vendor Company Name *'), 'Megalodon Supply W.L.L.');
  await tester.enterText(find.widgetWithText(TextField, 'Item / Material description'), 'Steel Pitchers');
  await tester.enterText(find.widgetWithText(TextField, 'Qty (1)'), '2');
  await tester.enterText(find.widgetWithText(TextField, 'Cost BHD (0.000)'), '15.000');
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Save & Post to Ledger'));
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('Megalodon Supply W.L.L.'));
  assertNoFlutterErrors(tester, 'megalodon real UI purchase bill');

  // 9. Journal Entries Search + Date Filter Verification
  await tester.tap(find.text('Journal Entries').first);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.widgetWithText(TextField, 'Search journal entries by reference number, source, or description...'),
    'Megalodon Updated Cash Journal',
  );
  await tester.pumpAndSettle();
  await pumpUntilFound(tester, find.textContaining('Megalodon Updated Cash Journal'));
  assertNoFlutterErrors(tester, 'megalodon journal entries search');

  // 10. Customer Name Link in Table -> Customer 360 Drawer + SOA PDF & XLSX Output Check
  await tester.tap(find.text('Invoices').first);
  await tester.pumpAndSettle();
  final custLink = find.textContaining('Bahrain Bay Towers');
  if (custLink.evaluate().isNotEmpty) {
    await tester.ensureVisible(custLink.first);
    await tester.tap(custLink.first);
    await tester.pumpAndSettle();
    await pumpUntilFound(tester, find.textContaining('Statement of Accounts'));
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
  }

  // Verify PDF & XLSX SOA bytes build cleanly with final closing balance
  final firstCust = store.customers.first;
  final soa = store.buildLocalCustomerStatement(firstCust.id);
  final pdfBytes = StatementExportHelper.buildStatementPdf(
    companyName: ApexScope.of(tester.element(find.text('Invoices').first)).authService.currentCompany?.name ?? 'Apex',
    customerName: firstCust.name,
    dateRangeLabel: 'All Time',
    openingBalance: (soa['openingBalance'] as num).toDouble(),
    totalInvoiced: (soa['totalInvoiced'] as num).toDouble(),
    totalPaid: (soa['totalPaid'] as num).toDouble(),
    closingBalance: (soa['closingBalance'] as num).toDouble(),
    transactions: const [],
  );
  final xlsxBytes = XlsxExportHelper.buildStatementXlsx(
    companyName: 'Apex',
    customerName: firstCust.name,
    dateRangeLabel: 'All Time',
    openingBalance: (soa['openingBalance'] as num).toDouble(),
    totalInvoiced: (soa['totalInvoiced'] as num).toDouble(),
    totalPaid: (soa['totalPaid'] as num).toDouble(),
    closingBalance: (soa['closingBalance'] as num).toDouble(),
    transactions: const [],
  );
  expect(pdfBytes.length, greaterThan(200));
  expect(xlsxBytes.length, greaterThan(500));
  assertNoFlutterErrors(tester, 'megalodon complete');
}
