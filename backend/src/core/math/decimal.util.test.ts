import { describe, it, expect } from 'vitest';
import { BHDDecimal } from './decimal.util.js';
import Decimal from 'decimal.js';

describe('BHDDecimal Utility (Bahrain 3-decimal precision)', () => {
  it('should correctly round to 3 decimal places (fils precision)', () => {
    expect(BHDDecimal.format('10.5')).toBe('10.500');
    expect(BHDDecimal.format(1.2345)).toBe('1.235'); // Round half up
    expect(BHDDecimal.format(1.2344)).toBe('1.234');
  });

  it('should accurately calculate 10% Bahrain VAT', () => {
    const result = BHDDecimal.calculateVAT('100.000');
    expect(result.taxableAmount.toFixed(3)).toBe('100.000');
    expect(result.taxAmount.toFixed(3)).toBe('10.000');
    expect(result.grossTotal.toFixed(3)).toBe('110.000');
  });

  it('should accurately calculate 10% VAT on fractional prices', () => {
    // E.g. 1.250 BHD item (1 BHD 250 fils)
    const result = BHDDecimal.calculateVAT('1.250');
    expect(result.taxAmount.toFixed(3)).toBe('0.125'); // 125 fils VAT
    expect(result.grossTotal.toFixed(3)).toBe('1.375'); // 1 BHD 375 fils
  });

  it('should accurately calculate Moving Weighted Average Cost (AVCO)', () => {
    // Scenario: Shop has 10 units @ 1.000 BHD.
    // Purchases 10 more units @ 2.000 BHD.
    // New average should be exactly (10*1 + 10*2) / 20 = 30 / 20 = 1.500 BHD
    const currentQty = new Decimal(10);
    const currentCost = new Decimal('1.000');
    const receivedQty = new Decimal(10);
    const purchaseCost = new Decimal('2.000');

    const newAVCO = BHDDecimal.calculateNewAVCO(currentQty, currentCost, receivedQty, purchaseCost);
    expect(newAVCO.toFixed(3)).toBe('1.500');
  });

  it('should assert balanced debits and credits and reject unbalanced entries', () => {
    const debit = new Decimal('105.000');
    const credit = new Decimal('105.000');
    expect(() => BHDDecimal.assertBalanced(debit, credit, 'Test balanced')).not.toThrow();

    const unbalancedCredit = new Decimal('104.999');
    expect(() => BHDDecimal.assertBalanced(debit, unbalancedCredit, 'Test unbalanced')).toThrow(
      /Accounting Invariant Violation/
    );
  });
});
