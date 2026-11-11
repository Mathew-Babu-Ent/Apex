import { JournalLineDraft, TransactionEventType } from '../transaction.types.js';

export interface ITransactionRule<TContext> {
  readonly ruleCode: TransactionEventType;
  readonly version: number;
  readonly description: string;
  generateLines(context: TContext): JournalLineDraft[];
}
