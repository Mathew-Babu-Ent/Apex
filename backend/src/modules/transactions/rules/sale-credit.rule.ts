import Decimal from 'decimal.js';
import { ITransactionRule } from './base.rule.js';
import { JournalLineDraft, SaleCreditEventPayload } from '../transaction.types.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';

export class SaleCreditRuleV1 implements ITransactionRule<SaleCreditEventPayload> {
  readonly ruleCode = 'SALE_CREDIT' as const;
  readonly version = 1;
  readonly description = 'Sale on credit / invoice issued to Accounts Receivable';

  generateLines(ctx: SaleCreditEventPayload): JournalLineDraft[] {
    const subtotal = BHDDecimal.roundBHD(ctx.subtotal);
    const tax = BHDDecimal.roundBHD(ctx.taxAmount);
    const total = BHDDecimal.roundBHD(ctx.totalAmount);
    const cogs = ctx.costOfGoodsSold ? BHDDecimal.roundBHD(ctx.costOfGoodsSold) : new Decimal(0);

    const lines: JournalLineDraft[] = [
      // 1. Debit Accounts Receivable
      {
        accountCode: '1200',
        debit: total,
        credit: new Decimal(0),
        description: `Invoice ${ctx.referenceNumber} - Customer receivable`,
        partyId: ctx.partyId,
      },
      // 2. Credit Sales Revenue
      {
        accountCode: '4010',
        debit: new Decimal(0),
        credit: subtotal,
        description: `Invoice ${ctx.referenceNumber} - Product sales revenue`,
      },
      // 3. Credit Output VAT
      {
        accountCode: '2100',
        debit: new Decimal(0),
        credit: tax,
        description: `Invoice ${ctx.referenceNumber} - 10% Output VAT payable`,
      },
    ];

    if (cogs.greaterThan(0)) {
      lines.push(
        {
          accountCode: '5010',
          debit: cogs,
          credit: new Decimal(0),
          description: `Invoice ${ctx.referenceNumber} - Cost of Goods Sold`,
        },
        {
          accountCode: '1300',
          debit: new Decimal(0),
          credit: cogs,
          description: `Invoice ${ctx.referenceNumber} - Inventory relief`,
        }
      );
    }

    return lines;
  }
}
