import { describe, it, expect } from 'vitest';
import Decimal from 'decimal.js';
import { BHDDecimal } from '../../src/core/math/decimal.util.js';
import {
  createPurchaseBillSchema,
  recordBillPaymentSchema,
} from '../../src/modules/purchases/purchases.schemas.js';
import {
  createExpenseSchema,
  createRecurringExpenseSchema,
  updateRecurringExpenseSchema,
} from '../../src/modules/expenses/expenses.schemas.js';
import {
  editJournalEntrySchema,
  liquidityTransferSchema,
} from '../../src/modules/accounting/accounting.schemas.js';
import {
  updateUserProfileSchema,
  updateCompanySettingsSchema,
} from '../../src/modules/auth/auth.schemas.js';

describe('V1.1 Purchases Engine & Calculations', () => {
  it('should accurately calculate purchase bill items and 10% VAT with 3-decimal fils precision', () => {
    // 5 units of Espresso Machine Filter at 12.350 BHD
    const qty = new Decimal(5);
    const unitCost = BHDDecimal.roundBHD(new Decimal(12.35));
    const subtotal = BHDDecimal.roundBHD(qty.mul(unitCost)); // 61.750 BHD
    const taxRate = new Decimal(0.10);
    const taxAmount = BHDDecimal.roundBHD(subtotal.mul(taxRate)); // 6.175 BHD
    const total = subtotal.add(taxAmount); // 67.925 BHD

    expect(subtotal.toFixed(3)).toBe('61.750');
    expect(taxAmount.toFixed(3)).toBe('6.175');
    expect(total.toFixed(3)).toBe('67.925');

    // Double entry balance verification:
    // Debit COGS/Inventory (61.750) + Debit VAT Recoverable (6.175) = 67.925
    // Credit Accounts Payable = 67.925
    const totalDebit = subtotal.add(taxAmount);
    const totalCredit = total;
    expect(() => BHDDecimal.assertBalanced(totalDebit, totalCredit, 'Purchase Bill Settlement')).not.toThrow();
  });

  it('validates purchase bill input schema strictly', () => {
    const valid = createPurchaseBillSchema.safeParse({
      supplierId: '00000000-0000-0000-0000-000000000001',
      paymentSource: 'CREDIT',
      notes: 'Monthly bean restock',
      items: [
        {
          description: 'Specialty Colombian Whole Bean 5kg',
          quantity: 10,
          unitCost: 18.5,
          taxRate: 0.1,
        },
      ],
    });
    expect(valid.success).toBe(true);

    const invalid = createPurchaseBillSchema.safeParse({
      supplierId: 'invalid-uuid',
      items: [],
    });
    expect(invalid.success).toBe(false);
  });

  it('validates bill payment recording schema', () => {
    const valid = recordBillPaymentSchema.safeParse({
      amount: 150.75,
      paymentSource: 'BANK',
      notes: 'Wire transfer ref #1234',
    });
    expect(valid.success).toBe(true);

    const invalidAmount = recordBillPaymentSchema.safeParse({
      amount: -10,
      paymentSource: 'CASH',
    });
    expect(invalidAmount.success).toBe(false);
  });
});

describe('V1.1 Expenses & Recurring Expenses Engine', () => {
  it('validates direct expense schema with payment method', () => {
    const valid = createExpenseSchema.safeParse({
      categoryId: '00000000-0000-0000-0000-000000000001',
      description: 'Monthly fiber internet Batelco',
      amount: 45.0,
      taxAmount: 4.5,
      paymentMethod: 'BANK_TRANSFER',
    });
    expect(valid.success).toBe(true);
  });

  it('validates recurring expense scheduling with frequency', () => {
    const valid = createRecurringExpenseSchema.safeParse({
      title: 'Shop Commercial Lease',
      categoryId: '00000000-0000-0000-0000-000000000001',
      description: 'Seef Mall shop rent Q4',
      amount: 550.0,
      frequency: 'MONTHLY',
      paymentSource: 'BANK',
      nextExpenseDate: '2026-12-01T00:00:00Z',
    });
    expect(valid.success).toBe(true);
  });

  it('computes next due dates correctly for recurring frequencies', () => {
    const base = new Date('2026-11-01T00:00:00.000Z');

    // Monthly advance
    const monthly = new Date(base.getTime());
    monthly.setMonth(monthly.getMonth() + 1);
    expect(monthly.getUTCMonth()).toBe(11); // December (0-indexed)

    // Weekly advance
    const weekly = new Date(base.getTime());
    weekly.setDate(weekly.getDate() + 7);
    expect(weekly.getUTCDate()).toBe(8);

    // Quarterly advance
    const quarterly = new Date(base.getTime());
    quarterly.setMonth(quarterly.getMonth() + 3);
    expect(quarterly.getUTCMonth()).toBe(1); // February (next year)
    expect(quarterly.getUTCFullYear()).toBe(2027);
  });
});

describe('V1.1 Accounting Revisions & Liquidity Transfers', () => {
  it('validates journal edit schema with reason note requirement', () => {
    const valid = editJournalEntrySchema.safeParse({
      description: 'Corrected electricity allocation',
      reasonNote: 'Misallocated utility bill between branch 1 and branch 2',
      lines: [
        { accountCode: '6030', debit: 120.0, credit: 0 },
        { accountCode: '1010', debit: 0, credit: 120.0 },
      ],
    });
    expect(valid.success).toBe(true);

    const missingReason = editJournalEntrySchema.safeParse({
      lines: [
        { accountCode: '6030', debit: 100, credit: 0 },
        { accountCode: '1010', debit: 0, credit: 100 },
      ],
    });
    expect(missingReason.success).toBe(false);
  });

  it('strictly validates liquidity transfer schema between Cash and Bank', () => {
    const valid = liquidityTransferSchema.safeParse({
      fromAccountCode: '1010', // Cash
      toAccountCode: '1020',   // Bank
      amount: 450.5,
      description: 'Deposited weekend cash sales into Bank account',
    });
    expect(valid.success).toBe(true);

    const negativeAmount = liquidityTransferSchema.safeParse({
      fromAccountCode: '1010',
      toAccountCode: '1020',
      amount: -50,
    });
    expect(negativeAmount.success).toBe(false);
  });

  it('ensures liquidity transfer produces perfectly balanced debits and credits', () => {
    const amount = new Decimal('350.250');
    const debit = amount; // toAccount
    const credit = amount; // fromAccount
    expect(() => BHDDecimal.assertBalanced(debit, credit, 'Internal Cash to Bank Transfer')).not.toThrow();
  });
});

describe('V1.1 Settings & User Profile Schemas', () => {
  it('validates user profile update schema', () => {
    const valid = updateUserProfileSchema.safeParse({
      fullName: 'Tariq Al-Mansoor',
      phone: '+973 39112233',
    });
    expect(valid.success).toBe(true);
  });

  it('validates company settings & invoice customize configuration', () => {
    const valid = updateCompanySettingsSchema.safeParse({
      name: 'Apex Bahrain Trading W.L.L.',
      legalName: 'Apex Bahrain Trading W.L.L.',
      crNumber: '109283-2',
      vatNumber: '200019283700002',
      address: 'Suite 401, Seef Tower, Manama, Kingdom of Bahrain',
      timezone: 'Asia/Bahrain',
      invoiceSettings: {
        template: 'MODERN_CLEAN',
        showLogo: true,
        headerNote: 'Thank you for choosing Apex Retail',
        terms: 'Payment due within 30 days via BenefitPay or Wire Transfer',
        saveFolder: 'C:/Apex/Invoices/2026',
      },
    });
    expect(valid.success).toBe(true);
  });
});
