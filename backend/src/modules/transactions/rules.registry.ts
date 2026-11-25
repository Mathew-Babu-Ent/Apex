import { ITransactionRule } from './rules/base.rule.js';
import { SaleCashRuleV1 } from './rules/sale-cash.rule.js';
import { SaleCreditRuleV1 } from './rules/sale-credit.rule.js';
import { SaleRefundRuleV1 } from './rules/sale-refund.rule.js';
import { ExpenseRuleV1 } from './rules/expense.rule.js';
import { CreditNoteRuleV1 } from './rules/credit-note.rule.js';
import { VendorCreditRuleV1 } from './rules/vendor-credit.rule.js';
import { TransactionEventType } from './transaction.types.js';
import { NotFoundError } from '../../core/errors/app.error.js';

export class TransactionRulesRegistry {
  private static rules = new Map<string, ITransactionRule<unknown>>();

  static {
    // Register active rules
    this.register(new SaleCashRuleV1());
    this.register(new SaleCreditRuleV1());
    this.register(new SaleRefundRuleV1());
    this.register(new ExpenseRuleV1());
    this.register(new CreditNoteRuleV1());
    this.register(new VendorCreditRuleV1());
  }

  static register<T>(rule: ITransactionRule<T>) {
    const key = `${rule.ruleCode}:v${rule.version}`;
    this.rules.set(key, rule as ITransactionRule<unknown>);
  }

  static getRule<T>(eventType: TransactionEventType, version = 1): ITransactionRule<T> {
    const key = `${eventType}:v${version}`;
    const rule = this.rules.get(key);
    if (!rule) {
      throw new NotFoundError(`Transaction Rule '${eventType}' version ${version}`);
    }
    return rule as ITransactionRule<T>;
  }
}
