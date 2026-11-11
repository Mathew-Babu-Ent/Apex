import Decimal from 'decimal.js';

// Configure Decimal for financial precision
Decimal.set({
  precision: 28,
  rounding: Decimal.ROUND_HALF_UP,
  toExpNeg: -9,
  toExpPos: 28,
});

export const BHD_DECIMALS = 3; // 1 BHD = 1,000 Fils
export const STANDARD_BAHRAIN_VAT_RATE = new Decimal('0.100'); // 10%

export class BHDDecimal {
  /**
   * Parse any numeric representation into a strict Decimal.
   */
  static parse(val: string | number | Decimal): Decimal {
    if (val instanceof Decimal) return val;
    return new Decimal(val);
  }

  /**
   * Round to 3 decimal places (standard Bahrain Dinar precision).
   */
  static roundBHD(val: string | number | Decimal): Decimal {
    return this.parse(val).toDecimalPlaces(BHD_DECIMALS, Decimal.ROUND_HALF_UP);
  }

  /**
   * Format decimal to string with exactly 3 decimal places (e.g. "12.500").
   */
  static format(val: string | number | Decimal): string {
    return this.roundBHD(val).toFixed(BHD_DECIMALS);
  }

  /**
   * Compute 10% Bahrain VAT from taxable subtotal.
   */
  static calculateVAT(subtotal: string | number | Decimal, rate: Decimal = STANDARD_BAHRAIN_VAT_RATE): {
    taxableAmount: Decimal;
    taxAmount: Decimal;
    grossTotal: Decimal;
  } {
    const net = this.roundBHD(subtotal);
    const tax = this.roundBHD(net.mul(rate));
    const gross = net.add(tax);

    return {
      taxableAmount: net,
      taxAmount: tax,
      grossTotal: gross,
    };
  }

  /**
   * Moving Weighted Average Cost (AVCO) calculation when new purchase arrives.
   */
  static calculateNewAVCO(
    currentQty: Decimal,
    currentCost: Decimal,
    receivedQty: Decimal,
    purchaseCost: Decimal
  ): Decimal {
    const totalQty = currentQty.add(receivedQty);
    if (totalQty.lessThanOrEqualTo(0)) {
      return this.roundBHD(purchaseCost);
    }

    const currentTotalVal = currentQty.mul(currentCost);
    const newPurchaseVal = receivedQty.mul(purchaseCost);
    const newTotalVal = currentTotalVal.add(newPurchaseVal);

    return this.roundBHD(newTotalVal.div(totalQty));
  }

  /**
   * Strictly asserts that total debits equal total credits.
   * Throws if absolute difference > 0.0001 BHD.
   */
  static assertBalanced(totalDebit: Decimal, totalCredit: Decimal, contextMemo: string = ''): void {
    const diff = totalDebit.sub(totalCredit).abs();
    if (diff.greaterThan(new Decimal('0.0001'))) {
      throw new Error(
        `Accounting Invariant Violation: Journal entry is UNBALANCED by ${diff.toFixed(BHD_DECIMALS)} BHD (${contextMemo}). Total Debit: ${totalDebit.toFixed(BHD_DECIMALS)}, Total Credit: ${totalCredit.toFixed(BHD_DECIMALS)}`
      );
    }
  }
}
