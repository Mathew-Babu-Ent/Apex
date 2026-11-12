import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/utils/receipt_pdf_helper.dart';

void main() {
  test('ReceiptPdfHelper generates valid PDF 1.4 binary with line items and totals', () {
    final bytes = ReceiptPdfHelper.buildReceiptPdf(
      companyName: 'Apex Test Co.',
      crNumber: '12345-1',
      vatNumber: '200011223300002',
      documentTitle: 'TAX INVOICE & RECEIPT',
      documentNumber: 'REC-2026-0001',
      dateStr: '2026-11-12',
      partyLabel: 'Walk-in Customer',
      paymentMethod: 'Cash',
      lines: const [
        PdfReceiptLine(description: 'Specialty Coffee', quantity: 2, unitPrice: 2.5, lineTotal: 5.0),
      ],
      subtotal: 5.0,
      taxTotal: 0.5,
      total: 5.5,
    );

    final text = latin1.decode(bytes);
    expect(text.startsWith('%PDF-1.4'), isTrue);
    expect(text.trimRight().endsWith('%%EOF'), isTrue);
    expect(text.contains('REC-2026-0001'), isTrue);
    expect(text.contains('BHD 5.500'), isTrue);
  });

  test('Unified InvoiceModel, CustomerModel, and ExpenseModel parse V1.0.1 fields cleanly', () {
    final expInv = InvoiceModel.fromJson({
      'id': 'e1',
      'invoiceNumber': 'EXP-AAAAAA',
      'invoiceType': 'EXPENSES',
      'categoryLabel': 'Expenses/Rent & Lease',
      'partyName': 'Seef Tower',
      'subtotal': 400,
      'taxTotal': 0,
      'total': 400,
      'amountPaid': 400,
      'status': 'PAID',
      'isReadOnlyEntry': true,
    });
    expect(expInv.invoiceType, 'EXPENSES');
    expect(expInv.categoryLabel, 'Expenses/Rent & Lease');
    expect(expInv.isReadOnlyEntry, isTrue);

    final tabCust = CustomerModel.fromJson({
      'id': 'c1',
      'name': 'Ali Coffee Tab',
      'category': 'TAB',
      'receivablesBalance': 14.5,
      'payablesBalance': 2.0,
    });
    expect(tabCust.category, 'TAB');
    expect(tabCust.categoryDisplayLabel, 'Tabs');
    expect(tabCust.receivablesBalance, 14.5);
    expect(tabCust.payablesBalance, 2.0);

    final exp = ExpenseModel.fromJson({
      'id': 'x1',
      'category': {'id': 'cat1', 'name': 'Other'},
      'description': 'Taxi',
      'total': 3.5,
      'paymentMethod': 'CASH',
      'expenseDate': '2026-11-12T00:00:00.000Z',
      'receiptFileName': 'taxi.png',
    });
    expect(exp.category, 'Other');
    expect(exp.paymentSource, 'Cash');
    expect(exp.hasReceipt, isTrue);
  });
}
