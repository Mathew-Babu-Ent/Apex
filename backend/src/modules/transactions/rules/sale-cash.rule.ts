import Decimal from 'decimal.js';
import { ITransactionRule } from './base.rule.js';
import { JournalLineDraft, SaleCashEventPayload } from '../transaction.types.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';

export class SaleCashRuleV1 implements ITransactionRule<SaleCashEventPayload> {
  readonly ruleCode = 'SALE_CASH' as const;
  readonly version = 1;
  readonly description = 'Immediate paid sale with 10% Bahrain VAT and inventory relief (AVCO COGS)';

  generateLines(ctx: SaleCashEventPayload): JournalLineDraft[] {
    const paymentAccount = ctx.paymentAccountCode || '1010'; // Default Cash on Hand
    const subtotal = BHDDecimal.roundBHD(ctx.subtotal);
    const tax = BHDDecimal.roundBHD(ctx.taxAmount);
    const total = BHDDecimal.roundBHD(ctx.totalAmount);
    const cogs = ctx.costOfGoodsSold ? BHDDecimal.roundBHD(ctx.costOfGoodsSold) : new Decimal(0);

    const lines: JournalLineDraft[] = [];

    // 1. Debit Cash/Bank for payment(s) received (split or single)
    if (ctx.paymentLines && ctx.paymentLines.length > 0) {
      for (const p of ctx.paymentLines) {
        lines.push({
          accountCode: p.accountCode,
          debit: BHDDecimal.roundBHD(p.amount),
          credit: new Decimal(0),
          description: `Receipt ${ctx.referenceNumber} - Payment received (${p.accountCode})`,
          ...(p.accountCode === '1200' && (p.partyId ?? ctx.partyId)
            ? { partyId: p.partyId ?? ctx.partyId }
            : {}),
        });
      }
    } else {
      lines.push({
        accountCode: paymentAccount,
        debit: total,
        credit: new Decimal(0),
        description: `Receipt ${ctx.referenceNumber} - Payment received`,
        ...(paymentAccount === '1200' && ctx.partyId ? { partyId: ctx.partyId } : {}),
      });
    }

    // 2. Credit Product Sales Revenue for net subtotal
    lines.push(
      {
        accountCode: '4010',
        debit: new Decimal(0),
        credit: subtotal,
        description: `Receipt ${ctx.referenceNumber} - Product sales revenue`,
      },
      // 3. Credit VAT Output Tax (10% Bahrain NBR)
      {
        accountCode: '2100',
        debit: new Decimal(0),
        credit: tax,
        description: `Receipt ${ctx.referenceNumber} - 10% Output VAT payable`,
      }
    );

    // 4. Inventory relief & COGS recognition (if physical items sold)
    if (cogs.greaterThan(0)) {
      lines.push(
        {
          accountCode: '5010', // COGS
          debit: cogs,
          credit: new Decimal(0),
          description: `Receipt ${ctx.referenceNumber} - Cost of Goods Sold`,
        },
        {
          accountCode: '1300', // Merchandise Inventory
          debit: new Decimal(0),
          credit: cogs,
          description: `Receipt ${ctx.referenceNumber} - Inventory relief`,
        }
      );
    }

    return lines;
  }
}
