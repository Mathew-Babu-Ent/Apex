import Decimal from 'decimal.js';
import { ITransactionRule } from './base.rule.js';
import { JournalLineDraft, VendorCreditEventPayload } from '../transaction.types.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';

/**
 * Vendor Credit Note GL Posting Rule:
 * Reduces Accounts Payable liability (Dr 2010),
 * reversing Expense/COGS/Inventory (Cr creditAccountCode) and Recoverable Input VAT (Cr 2110).
 */
export class VendorCreditRuleV1 implements ITransactionRule<VendorCreditEventPayload> {
  readonly ruleCode = 'VENDOR_CREDIT' as const;
  readonly version = 1;
  readonly description = 'Supplier Vendor Credit reducing Accounts Payable, Input VAT, and purchase expense/inventory';

  generateLines(ctx: VendorCreditEventPayload): JournalLineDraft[] {
    const subtotal = BHDDecimal.roundBHD(ctx.subtotal);
    const tax = BHDDecimal.roundBHD(ctx.taxAmount);
    const total = BHDDecimal.roundBHD(ctx.totalAmount);
    const creditAccountCode = ctx.creditAccountCode || '5010';

    const lines: JournalLineDraft[] = [
      // 1. Debit Accounts Payable (reduces supplier payable liability)
      {
        accountCode: '2010',
        debit: total,
        credit: new Decimal(0),
        description: `Vendor Credit ${ctx.referenceNumber} - Accounts Payable reduction`,
        partyId: ctx.partyId,
      },
    ];

    // 2. Credit Inventory (1300), COGS (5010), or custom Expense account
    if (subtotal.gt(0)) {
      lines.push({
        accountCode: creditAccountCode,
        debit: new Decimal(0),
        credit: subtotal,
        description: `Vendor Credit ${ctx.referenceNumber} - Purchase return / credit allowance`,
      });
    }

    // 3. Credit VAT Input Tax (reverses previously claimed recoverable VAT)
    if (tax.gt(0)) {
      lines.push({
        accountCode: '2110',
        debit: new Decimal(0),
        credit: tax,
        description: `Vendor Credit ${ctx.referenceNumber} - Recoverable Input VAT reversal`,
      });
    }

    return lines;
  }
}
