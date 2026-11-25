import { describe, it, expect } from 'vitest';
import Decimal from 'decimal.js';
import { CreditNoteRuleV1 } from '../../src/modules/transactions/rules/credit-note.rule.js';
import { VendorCreditRuleV1 } from '../../src/modules/transactions/rules/vendor-credit.rule.js';

describe('Phase 2 Transaction Engine Rules (Credit Notes & Vendor Credits)', () => {
  it('CreditNoteRuleV1 generates balanced Dr 4010/2100/1300 and Cr 1200/5010 journal lines', () => {
    const rule = new CreditNoteRuleV1();
    const lines = rule.generateLines({
      companyId: 'comp-1',
      userId: 'user-1',
      referenceId: 'cn-1',
      referenceNumber: 'CN-2026-0001',
      description: 'Return of 2 laptops',
      subtotal: new Decimal('100.000'),
      taxAmount: new Decimal('10.000'),
      totalAmount: new Decimal('110.000'),
      costOfGoodsSold: new Decimal('65.000'),
    });

    expect(lines).toHaveLength(5);
    const totalDebit = lines.reduce((sum, l) => sum.add(l.debit), new Decimal(0));
    const totalCredit = lines.reduce((sum, l) => sum.add(l.credit), new Decimal(0));

    expect(totalDebit.toFixed(3)).toBe('175.000');
    expect(totalCredit.toFixed(3)).toBe('175.000');
    expect(lines.find((l) => l.accountCode === '4010')?.debit.toFixed(3)).toBe('100.000');
    expect(lines.find((l) => l.accountCode === '2100')?.debit.toFixed(3)).toBe('10.000');
    expect(lines.find((l) => l.accountCode === '1200')?.credit.toFixed(3)).toBe('110.000');
    expect(lines.find((l) => l.accountCode === '1300')?.debit.toFixed(3)).toBe('65.000');
    expect(lines.find((l) => l.accountCode === '5010')?.credit.toFixed(3)).toBe('65.000');
  });

  it('VendorCreditRuleV1 generates balanced Dr 2010 AP and Cr Inventory/Cost + Input VAT 2110 lines', () => {
    const rule = new VendorCreditRuleV1();
    const lines = rule.generateLines({
      companyId: 'comp-1',
      userId: 'user-1',
      referenceId: 'vc-1',
      referenceNumber: 'VC-2026-0001',
      description: 'Defective monitor return to supplier',
      subtotal: new Decimal('200.000'),
      taxAmount: new Decimal('20.000'),
      totalAmount: new Decimal('220.000'),
      creditAccountCode: '1300',
      supplierId: 'sup-1',
    });

    expect(lines).toHaveLength(3);
    const totalDebit = lines.reduce((sum, l) => sum.add(l.debit), new Decimal(0));
    const totalCredit = lines.reduce((sum, l) => sum.add(l.credit), new Decimal(0));

    expect(totalDebit.toFixed(3)).toBe('220.000');
    expect(totalCredit.toFixed(3)).toBe('220.000');
    expect(lines.find((l) => l.accountCode === '2010')?.debit.toFixed(3)).toBe('220.000');
    expect(lines.find((l) => l.accountCode === '1300')?.credit.toFixed(3)).toBe('200.000');
    expect(lines.find((l) => l.accountCode === '2110')?.credit.toFixed(3)).toBe('20.000');
  });
});
