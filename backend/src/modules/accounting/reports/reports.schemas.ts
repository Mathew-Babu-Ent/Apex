import { z } from 'zod';

const dateStringSchema = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/, 'Date must be in YYYY-MM-DD format');

const uuidListSchema = z
  .union([z.array(z.string().uuid()), z.string()])
  .optional()
  .transform((val) => {
    if (!val) return undefined;
    const raw = Array.isArray(val) ? val : val.split(',');
    const cleaned = raw.map((s) => s.trim()).filter((s) => s.length > 0);
    if (cleaned.length === 0) return undefined;
    for (const id of cleaned) {
      z.string().uuid().parse(id);
    }
    return cleaned;
  });

export const accountFilterModeSchema = z
  .enum(['ALL', 'WITH_TRANSACTIONS', 'NON_ZERO'])
  .default('ALL');

export const trialBalanceQuerySchema = z.object({
  mode: z.enum(['AS_OF', 'RANGE']).default('AS_OF'),
  asOfDate: dateStringSchema.optional(),
  startDate: dateStringSchema.optional(),
  endDate: dateStringSchema.optional(),
  compareAsOfDate: dateStringSchema.optional(),
  accountFilter: accountFilterModeSchema,
  groupIds: uuidListSchema,
  accountIds: uuidListSchema,
});

export type TrialBalanceQuery = z.infer<typeof trialBalanceQuerySchema>;

export const generalLedgerQuerySchema = z.object({
  accountId: z.string().uuid().optional(),
  accountCode: z.string().optional(),
  startDate: dateStringSchema.optional(),
  endDate: dateStringSchema.optional(),
  limit: z.coerce.number().int().min(1).max(500).default(100),
  offset: z.coerce.number().int().min(0).default(0),
});

export type GeneralLedgerQuery = z.infer<typeof generalLedgerQuerySchema>;

export const profitAndLossQuerySchema = z.object({
  startDate: dateStringSchema.optional(),
  endDate: dateStringSchema.optional(),
  basis: z.enum(['ACCRUAL', 'CASH']).default('ACCRUAL'),
  compareStartDate: dateStringSchema.optional(),
  compareEndDate: dateStringSchema.optional(),
  accountFilter: accountFilterModeSchema,
  groupIds: uuidListSchema,
  accountIds: uuidListSchema,
});

export type ProfitAndLossQuery = z.infer<typeof profitAndLossQuerySchema>;

export const balanceSheetQuerySchema = z.object({
  asOfDate: dateStringSchema.optional(),
  compareAsOfDate: dateStringSchema.optional(),
  accountFilter: accountFilterModeSchema,
  groupIds: uuidListSchema,
  accountIds: uuidListSchema,
});

export type BalanceSheetQuery = z.infer<typeof balanceSheetQuerySchema>;
