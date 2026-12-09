import { z } from 'zod';

export const syncMutationSchema = z.object({
  id: z.string().uuid(),
  entityType: z.enum([
    'SALE',
    'EXPENSE',
    'EXPENSE_CATEGORY',
    'EXPENSE_UPDATE',
    'EXPENSE_DELETE',
    'EXPENSE_SETTLEMENT',
    'EXPENSE_PAYMENT_REVERT',
    'RECURRING_EXPENSE',
    'RECURRING_EXPENSE_UPDATE',
    'INVOICE',
    'INVOICE_STATUS',
    'INVOICE_CANCEL',
    'CUSTOMER',
    'PRODUCT',
    'CATEGORY',
    'SUPPLIER',
    'STOCK_MOVEMENT',
    'ACCOUNT',
    'JOURNAL_ENTRY',
    'LIQUIDITY_TRANSFER',
    'PURCHASE_BILL',
    'PURCHASE_PAY',
    'CREDIT_NOTE',
    'CREDIT_NOTE_APPLY',
    'CREDIT_NOTE_REFUND',
    'CREDIT_NOTE_VOID',
    'VENDOR_CREDIT',
    'VENDOR_CREDIT_APPLY',
    'VENDOR_CREDIT_REFUND',
    'VENDOR_CREDIT_VOID',
    'ESTIMATE',
    'ESTIMATE_STATUS',
    'PURCHASE_ORDER',
    'PURCHASE_ORDER_STATUS',
    'RECEIPT_VOUCHER',
    'RECEIPT_VOUCHER_VOID',
    'PAYMENT_VOUCHER',
    'PAYMENT_VOUCHER_VOID',
    'DELIVERY_NOTE',
    'DELIVERY_NOTE_STATUS',
    'CATEGORIZATION_RULE',
    'ONBOARDING_TRIAL_BALANCE',
    'ONBOARDING_SUBLEDGERS',
    'ONBOARDING_INVENTORY',
    'ONBOARDING_EXPENSES',
    'ONBOARDING_BATCH_ROLLBACK',
    'BANK_RECONCILIATION',
    'BANK_RECONCILIATION_IMPORT',
    'BANK_RECONCILIATION_MATCH',
    'BANK_RECONCILIATION_POST_MATCH',
    'BANK_RECONCILIATION_COMPLETE',
  ]),
  action: z.enum(['CREATE', 'UPDATE', 'DELETE']),
  entityId: z.string(),
  payload: z.record(z.any()),
  clientTimestamp: z.string(),
});

export const pushSyncSchema = z.object({
  deviceId: z.string().optional(),
  registerNumber: z.string().optional(),
  mutations: z.array(syncMutationSchema).max(100),
});

export const pullSyncQuerySchema = z.object({
  since: z.string().optional(),
  limit: z.coerce.number().int().min(1).max(500).default(250),
});

export type SyncMutation = z.infer<typeof syncMutationSchema>;
export type PushSyncInput = z.infer<typeof pushSyncSchema>;
export type PullSyncQuery = z.infer<typeof pullSyncQuerySchema>;
