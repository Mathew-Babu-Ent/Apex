import Decimal from 'decimal.js';
import { ITransactionRule } from './base.rule.js';
import { JournalLineDraft, ExpenseEventPayload } from '../transaction.types.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';

export class ExpenseRuleV1 implements ITransactionRule<ExpenseEventPayload> {
  readonly ruleCode = 'EXPENSE_PAYMENT' as const;
  readonly version = 1;
  readonly description = 'Operating expense payment with optional recoverable VAT';

  generateLines(ctx: ExpenseEventPayload): JournalLineDraft[] {
    const paymentAccount = ctx.paymentAccountCode || '1010';
    const netAmount = BHDDecimal.roundBHD(ctx.amount);
    const tax = ctx.taxAmount ? BHDDecimal.roundBHD(ctx.taxAmount) : new Decimal(0);
    const total = BHDDecimal.roundBHD(ctx.totalAmount);

    const lines: JournalLineDraft[] = [
      // 1. Debit Operating Expense account
      {
        accountCode: ctx.expenseAccountCode,
        debit: netAmount,
        credit: new Decimal(0),
        description: `Expense ${ctx.referenceNumber} - ${ctx.description}`,
      },
    ];

    // 2. Debit VAT Input Tax (Recoverable from NBR) if applicable
    if (tax.greaterThan(0)) {
      lines.push({
        accountCode: '2110', // VAT Input
        debit: tax,
        credit: new Decimal(0),
        description: `Expense ${ctx.referenceNumber} - 10% Recoverable Input VAT`,
      });
    }

    // 3. Credit Cash/Bank
    lines.push({
      accountCode: paymentAccount,
      debit: new Decimal(0),
      credit: total,
      description: `Expense ${ctx.referenceNumber} - Payment outflow`,
    });

    return lines;
  }
}
