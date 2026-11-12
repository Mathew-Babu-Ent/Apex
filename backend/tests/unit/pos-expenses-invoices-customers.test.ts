import { describe, it, expect } from 'vitest';
import { createExpenseSchema } from '../../src/modules/expenses/expenses.schemas.js';
import {
  createCustomerSchema,
  createInvoiceSchema,
  customerTabTransactionSchema,
  updateInvoiceStatusSchema,
} from '../../src/modules/invoicing/invoicing.schemas.js';
import { paymentSplitSchema } from '../../src/modules/pos/pos.schemas.js';

describe('POS, Expenses, Unified Invoices & Customers/Tabs V1.0.1 Schemas', () => {
  it('allows creating an invoice without an existing customerId (walk-in or inlineCustomer)', () => {
    const walkIn = createInvoiceSchema.parse({
      dueDate: '2026-12-31',
      lines: [{ description: 'Walk-in Service', quantity: 2, unitPrice: 10, taxRate: 0.1 }],
    });
    expect(walkIn.customerId).toBeUndefined();

    const inline = createInvoiceSchema.parse({
      dueDate: '2026-12-31',
      inlineCustomer: { name: 'Inline Buyer', category: 'CORPORATE', phone: '+973 17000001' },
      lines: [{ description: 'Item', quantity: 1, unitPrice: 5, taxRate: 0.1 }],
    });
    expect(inline.inlineCustomer?.category).toBe('CORPORATE');
  });

  it('allows paymentMethod on invoice status updates for AR Cash/Bank settlement', () => {
    const res = updateInvoiceStatusSchema.parse({
      status: 'PAID',
      amountPaid: 25,
      paymentMethod: 'CASH',
    });
    expect(res.paymentMethod).toBe('CASH');
  });

  it('validates expense attachment size caps and customer categories / tab transactions', () => {
    expect(
      createExpenseSchema.safeParse({
        categoryId: '11111111-1111-1111-1111-111111111111',
        description: 'Misc taxi',
        amount: 4.5,
        paymentMethod: 'CASH',
        receiptFileName: 'taxi.png',
        receiptFileData: 'A'.repeat(750_001),
      }).success
    ).toBe(false);

    const cust = createCustomerSchema.parse({
      name: 'Ahmed Tab Account',
      category: 'TAB',
      phone: '+973 33001122',
    });
    expect(cust.category).toBe('TAB');

    const tabAct = customerTabTransactionSchema.parse({
      action: 'COLLECT_PAYMENT',
      amount: 15.5,
      paymentMethod: 'BANK',
    });
    expect(tabAct.action).toBe('COLLECT_PAYMENT');
  });

  it('supports CREDIT payment method in POS checkout for Customer Tabs', () => {
    const split = paymentSplitSchema.parse({ method: 'CREDIT', amount: 12.5 });
    expect(split.method).toBe('CREDIT');
  });
});
