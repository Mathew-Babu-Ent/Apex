import Decimal from 'decimal.js';
import { ITransactionRule } from './base.rule.js';
import { JournalLineDraft, CreditNoteEventPayload } from '../transaction.types.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';

/**
 * Tax Credit Note GL Posting Rule (Bahrain NBR Standard):
 * Reverses Sales Revenue (Dr 4010) and Output VAT (Dr 2100),
 * reducing Accounts Receivable (Cr 1200) and optionally restoring Inventory (Dr 1300 / Cr 5010 COGS).
 */
export class CreditNoteRuleV1 implements ITransactionRule<CreditNoteEventPayload> {
  readonly ruleCode = 'CREDIT_NOTE' as const;
  readonly version = 1;
  readonly description = 'Tax Credit Note reversing sales revenue, output VAT liability, AR, and optionally restocking inventory';

  generateLines(ctx: CreditNoteEventPayload): JournalLineDraft[] {
    const subtotal = BHDDecimal.roundBHD(ctx.subtotal);
    const tax = BHDDecimal.roundBHD(ctx.taxAmount);
    const total = BHDDecimal.roundBHD(ctx.totalAmount);
    const cogs = ctx.costOfGoodsSold ? BHDDecimal.roundBHD(ctx.costOfGoodsSold) : new Decimal(0);

    const lines: JournalLineDraft[] = [];

    // 1. Debit Product Sales Revenue (reversing sales revenue)
    if (subtotal.gt(0)) {
      lines.push({
        accountCode: '4010',
        debit: subtotal,
        credit: new Decimal(0),
        description: `Credit Note ${ctx.referenceNumber} - Sales revenue reversal`,
      });
    }

    // 2. Debit VAT Output Tax (reducing VAT payable to NBR)
    if (tax.gt(0)) {
      lines.push({
        accountCode: '2100',
        debit: tax,
        credit: new Decimal(0),
        description: `Credit Note ${ctx.referenceNumber} - Output VAT reversal`,
      });
    }

    // 3. Credit Accounts Receivable (reduces receivable or establishes customer credit)
    lines.push({
      accountCode: '1200',
      debit: new Decimal(0),
      credit: total,
      description: `Credit Note ${ctx.referenceNumber} - Accounts Receivable credit`,
      partyId: ctx.partyId,
    });

    // 4. Optional Inventory Restock & COGS Reversal
    if (cogs.gt(0)) {
      lines.push(
        {
          accountCode: '1300',
          debit: cogs,
          credit: new Decimal(0),
          description: `Credit Note ${ctx.referenceNumber} - Returned stock restored to inventory`,
        },
        {
          accountCode: '5010',
          debit: new Decimal(0),
          credit: cogs,
          description: `Credit Note ${ctx.referenceNumber} - COGS reversal on returned stock`,
        }
      );
    }

    return lines;
  }
}
