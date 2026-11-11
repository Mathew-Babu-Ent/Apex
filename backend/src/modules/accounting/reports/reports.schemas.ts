import { z } from 'zod';

export const trialBalanceQuerySchema = z.object({
  asOfDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'asOfDate must be in YYYY-MM-DD format')
    .optional(),
});

export type TrialBalanceQuery = z.infer<typeof trialBalanceQuerySchema>;

export const generalLedgerQuerySchema = z.object({
  accountId: z.string().uuid().optional(),
  accountCode: z.string().optional(),
  startDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'startDate must be in YYYY-MM-DD format')
    .optional(),
  endDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'endDate must be in YYYY-MM-DD format')
    .optional(),
  limit: z.coerce.number().int().min(1).max(500).default(100),
  offset: z.coerce.number().int().min(0).default(0),
});

export type GeneralLedgerQuery = z.infer<typeof generalLedgerQuerySchema>;

export const profitAndLossQuerySchema = z.object({
  startDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'startDate must be in YYYY-MM-DD format')
    .optional(),
  endDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'endDate must be in YYYY-MM-DD format')
    .optional(),
});

export type ProfitAndLossQuery = z.infer<typeof profitAndLossQuerySchema>;

export const balanceSheetQuerySchema = z.object({
  asOfDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'asOfDate must be in YYYY-MM-DD format')
    .optional(),
});

export type BalanceSheetQuery = z.infer<typeof balanceSheetQuerySchema>;
