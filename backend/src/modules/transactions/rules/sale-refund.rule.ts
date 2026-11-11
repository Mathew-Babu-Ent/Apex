import Decimal from 'decimal.js';
import { ITransactionRule } from './base.rule.js';
import { JournalLineDraft, SaleRefundEventPayload } from '../transaction.types.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';

export class SaleRefundRuleV1 implements ITransactionRule<SaleRefundEventPayload> {
  readonly ruleCode = 'SALE_REFUND' as const;
  readonly version = 1;
  readonly description = 'Sale refund / return reversing revenue, tax liability, and restocking inventory';

  generateLines(ctx: SaleRefundEventPayload): JournalLineDraft[] {
    const refundAccount = ctx.refundAccountCode || '1010';
    const subtotal = BHDDecimal.roundBHD(ctx.subtotal);
    const tax = BHDDecimal.roundBHD(ctx.taxAmount);
    const total = BHDDecimal.roundBHD(ctx.totalAmount);
    const cogs = ctx.costOfGoodsSold ? BHDDecimal.roundBHD(ctx.costOfGoodsSold) : new Decimal(0);

    const lines: JournalLineDraft[] = [
      // 1. Debit Product Sales Revenue (reversing revenue)
      {
        accountCode: '4010',
        debit: subtotal,
        credit: new Decimal(0),
        description: `Refund ${ctx.referenceNumber} - Sales return / revenue reversal`,
      },
      // 2. Debit VAT Output Tax (reversing VAT liability)
      {
        accountCode: '2100',
        debit: tax,
        credit: new Decimal(0),
        description: `Refund ${ctx.referenceNumber} - Output VAT relief`,
      },
      // 3. Credit Cash/Bank (funds returned to customer)
      {
        accountCode: refundAccount,
        debit: new Decimal(0),
        credit: total,
        description: `Refund ${ctx.referenceNumber} - Refund payout`,
      },
    ];

    // 4. Restore inventory asset & reverse COGS if resalable stock returned
    if (cogs.greaterThan(0)) {
      lines.push(
        {
          accountCode: '1300', // Inventory restored
          debit: cogs,
          credit: new Decimal(0),
          description: `Refund ${ctx.referenceNumber} - Inventory restored`,
        },
        {
          accountCode: '5010', // COGS reversed
          debit: new Decimal(0),
          credit: cogs,
          description: `Refund ${ctx.referenceNumber} - COGS reversal`,
        }
      );
    }

    return lines;
  }
}
