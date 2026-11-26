import { z } from 'zod';

export const syncMutationSchema = z.object({
  id: z.string().uuid(),
  entityType: z.enum([
    'SALE',
    'EXPENSE',
    'INVOICE',
    'CUSTOMER',
    'PRODUCT',
    'CATEGORY',
    'SUPPLIER',
    'STOCK_MOVEMENT',
    'ACCOUNT',
    'JOURNAL_ENTRY',
    'PURCHASE_BILL',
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
