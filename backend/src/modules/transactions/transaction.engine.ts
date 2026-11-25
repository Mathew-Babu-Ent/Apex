import { Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { TransactionRulesRegistry } from './rules.registry.js';
import { JournalService } from '../accounting/journal.service.js';
import {
  TransactionEventType,
  SaleCashEventPayload,
  SaleCreditEventPayload,
  SaleRefundEventPayload,
  ExpenseEventPayload,
  CreditNoteEventPayload,
  VendorCreditEventPayload,
} from './transaction.types.js';

export type TransactionEventMap = {
  SALE_CASH: SaleCashEventPayload;
  SALE_CREDIT: SaleCreditEventPayload;
  SALE_REFUND: SaleRefundEventPayload;
  EXPENSE_PAYMENT: ExpenseEventPayload;
  CREDIT_NOTE: CreditNoteEventPayload;
  VENDOR_CREDIT: VendorCreditEventPayload;
};

export class TransactionEngine {
  /**
   * Process a business event through its registered transaction rule
   * and post an immutable double-entry journal entry atomically.
   */
  static async executeTransaction<T extends TransactionEventType>(
    eventType: T,
    payload: TransactionEventMap[T],
    ruleVersion = 1,
    tx: Prisma.TransactionClient = rawPrisma
  ) {
    // 1. Resolve rule from registry
    const rule = TransactionRulesRegistry.getRule<TransactionEventMap[T]>(eventType, ruleVersion);

    // 2. Generate journal lines draft
    const lines = rule.generateLines(payload);

    // 3. Post immutable journal entry via JournalService inside the database transaction
    const journalEntry = await JournalService.postEntry(
      {
        companyId: payload.companyId,
        userId: payload.userId,
        description: payload.description,
        referenceType: eventType,
        referenceId: payload.referenceId,
        ruleVersion: rule.version,
        lines,
      },
      tx
    );

    // 4. Record audit event
    await tx.auditLog.create({
      data: {
        companyId: payload.companyId,
        userId: payload.userId,
        action: `TRANSACTION_ENGINE_${eventType}`,
        entityType: 'JournalEntry',
        entityId: journalEntry.id,
        newState: {
          entryNumber: journalEntry.entryNumber,
          referenceNumber: payload.referenceNumber,
          ruleVersion: rule.version,
        },
      },
    });

    return journalEntry;
  }
}
