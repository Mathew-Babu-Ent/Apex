import { describe, it, expect } from 'vitest';
import Decimal from 'decimal.js';
import { BHDDecimal } from '../../../backend/src/core/math/decimal.util.js';
import { SaleCashRuleV1 } from '../../../backend/src/modules/transactions/rules/sale-cash.rule.js';
import { SaleCreditRuleV1 } from '../../../backend/src/modules/transactions/rules/sale-credit.rule.js';

describe('Unit Test: BHD Decimal Math & Bahrain Fiscal Rules', () => {
  it('strictly rounds to 3 decimal places using Banker’s Rounding', () => {
    const val1 = BHDDecimal.roundBHD(10.1234);
    expect(val1.toFixed(3)).toBe('10.123');

    const val2 = BHDDecimal.roundBHD(10.1236);
    expect(val2.toFixed(3)).toBe('10.124');

    const val3 = BHDDecimal.roundBHD('25.500');
    expect(val3.toFixed(3)).toBe('25.500');
  });

  it('calculates 10% Bahrain NBR VAT correctly on fractional sales', () => {
    const subtotal = new Decimal('14.250');
    const vat = BHDDecimal.roundBHD(subtotal.mul(0.10));
    expect(vat.toFixed(3)).toBe('1.425');

    const total = subtotal.add(vat);
    expect(total.toFixed(3)).toBe('15.675');
  });

  it('enforces AVCO Moving Weighted Average inventory recalculation', () => {
    // Initial inventory: 10 units @ 5.000 BHD = 50.000 BHD
    const currentStock = new Decimal(10);
    const currentCost = new Decimal('5.000');
    const currentVal = currentStock.mul(currentCost);

    // Incoming shipment: 10 units @ 8.000 BHD = 80.000 BHD
    const incomingQty = new Decimal(10);
    const incomingCost = new Decimal('8.000');
    const incomingVal = incomingQty.mul(incomingCost);

    // AVCO Formula: (50 + 80) / (10 + 10) = 130 / 20 = 6.500 BHD
    const totalQty = currentStock.add(incomingQty);
    const newAvco = BHDDecimal.roundBHD(currentVal.add(incomingVal).div(totalQty));

    expect(totalQty.toNumber()).toBe(20);
    expect(newAvco.toFixed(3)).toBe('6.500');

    // Sale of 4 units relieves COGS at moving AVCO 6.500 BHD = 26.000 BHD
    const unitsSold = new Decimal(4);
    const cogsRelieved = BHDDecimal.roundBHD(unitsSold.mul(newAvco));
    expect(cogsRelieved.toFixed(3)).toBe('26.000');

    // Remaining 16 units @ 6.500 = 104.000 BHD
    const remainingStock = totalQty.sub(unitsSold);
    const remainingValuation = BHDDecimal.roundBHD(remainingStock.mul(newAvco));
    expect(remainingStock.toNumber()).toBe(16);
    expect(remainingValuation.toFixed(3)).toBe('104.000');
  });
});

describe('Unit Test: Transaction Engine Rules & Double-Entry Equality', () => {
  it('Scenario 2: Cash Sale generates perfectly balanced journal lines: Sum(Debit) === Sum(Credit)', () => {
    const rule = new SaleCashRuleV1();
    const lines = rule.generateLines({
      companyId: 'company_1',
      userId: 'user_1',
      referenceId: 'sale_1',
      referenceNumber: 'REC-2026-0001',
      subtotal: new Decimal('100.000'),
      taxAmount: new Decimal('10.000'),
      totalAmount: new Decimal('110.000'),
      paymentAccountCode: '1010',
      costOfGoodsSold: new Decimal('65.000'),
    });

    // Verify accounts
    const cashLine = lines.find((l) => l.accountCode === '1010');
    const revLine = lines.find((l) => l.accountCode === '4010');
    const vatLine = lines.find((l) => l.accountCode === '2100');
    const cogsLine = lines.find((l) => l.accountCode === '5010');
    const invLine = lines.find((l) => l.accountCode === '1300');

    expect(cashLine).toBeDefined();
    expect(cashLine!.debit.toFixed(3)).toBe('110.000');

    expect(revLine).toBeDefined();
    expect(revLine!.credit.toFixed(3)).toBe('100.000');

    expect(vatLine).toBeDefined();
    expect(vatLine!.credit.toFixed(3)).toBe('10.000');

    expect(cogsLine).toBeDefined();
    expect(cogsLine!.debit.toFixed(3)).toBe('65.000');

    expect(invLine).toBeDefined();
    expect(invLine!.credit.toFixed(3)).toBe('65.000');

    // Absolute Double-Entry Balance Verification
    const totalDebit = lines.reduce((acc, l) => acc.add(l.debit), new Decimal(0));
    const totalCredit = lines.reduce((acc, l) => acc.add(l.credit), new Decimal(0));

    expect(totalDebit.toFixed(3)).toBe(totalCredit.toFixed(3));
    expect(totalDebit.toFixed(3)).toBe('175.000');
  });

  it('Scenario 1: Credit Sale debits Accounts Receivable (1200) with perfect balance', () => {
    const rule = new SaleCreditRuleV1();
    const lines = rule.generateLines({
      companyId: 'company_1',
      userId: 'user_1',
      referenceId: 'inv_1',
      referenceNumber: 'INV-2026-0001',
      description: 'Tax Invoice to B2B Customer',
      subtotal: new Decimal('250.000'),
      taxAmount: new Decimal('25.000'),
      totalAmount: new Decimal('275.000'),
      customerId: 'cust_1',
      costOfGoodsSold: new Decimal('120.000'),
    });

    const arLine = lines.find((l) => l.accountCode === '1200');
    const revLine = lines.find((l) => l.accountCode === '4010');
    const vatLine = lines.find((l) => l.accountCode === '2100');
    const cogsLine = lines.find((l) => l.accountCode === '5010');
    const invLine = lines.find((l) => l.accountCode === '1300');

    expect(arLine).toBeDefined();
    expect(arLine!.debit.toFixed(3)).toBe('275.000');

    expect(revLine!.credit.toFixed(3)).toBe('250.000');
    expect(vatLine!.credit.toFixed(3)).toBe('25.000');
    expect(cogsLine!.debit.toFixed(3)).toBe('120.000');
    expect(invLine!.credit.toFixed(3)).toBe('120.000');

    const totalDebit = lines.reduce((acc, l) => acc.add(l.debit), new Decimal(0));
    const totalCredit = lines.reduce((acc, l) => acc.add(l.credit), new Decimal(0));

    expect(totalDebit.toFixed(3)).toBe(totalCredit.toFixed(3));
    expect(totalDebit.toFixed(3)).toBe('395.000');
  });

  it('Scenario 3: Split / Partial Cash Sale balances across Cash and Accounts Receivable', () => {
    const rule = new SaleCashRuleV1();
    // Total sale 110.000 BHD: Customer pays 40.000 BHD cash, remainder 70.000 BHD on credit (AR)
    const lines = rule.generateLines({
      companyId: 'company_1',
      userId: 'user_1',
      referenceId: 'sale_split_1',
      referenceNumber: 'REC-2026-0002',
      subtotal: new Decimal('100.000'),
      taxAmount: new Decimal('10.000'),
      totalAmount: new Decimal('110.000'),
      paymentLines: [
        { accountCode: '1010', amount: new Decimal('40.000') }, // Cash received
        { accountCode: '1200', amount: new Decimal('70.000') }, // Accounts Receivable
      ],
      costOfGoodsSold: new Decimal('50.000'),
    });

    const cashLine = lines.find((l) => l.accountCode === '1010');
    const arLine = lines.find((l) => l.accountCode === '1200');

    expect(cashLine!.debit.toFixed(3)).toBe('40.000');
    expect(arLine!.debit.toFixed(3)).toBe('70.000');

    const totalDebit = lines.reduce((acc, l) => acc.add(l.debit), new Decimal(0));
    const totalCredit = lines.reduce((acc, l) => acc.add(l.credit), new Decimal(0));

    expect(totalDebit.toFixed(3)).toBe(totalCredit.toFixed(3));
  });
});
