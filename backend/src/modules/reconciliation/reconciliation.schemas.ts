import { z } from 'zod';
import { MAX_STATEMENT_LINES } from './statement-parser.js';

export const statementLineInputSchema = z.object({
  id: z.string().uuid().optional(),
  transactionDate: z.string().min(1, 'Transaction date is required.'),
  reference: z.string().max(120).optional().nullable(),
  description: z.string().max(255).optional().nullable(),
  amount: z.number().finite().refine((v) => v !== 0, 'Amount cannot be zero.'),
});

export const createReconciliationSchema = z.object({
  bankAccountId: z.string().uuid('Invalid bankAccountId UUID.').optional(),
  statementDate: z.string().min(1, 'Statement date is required.'),
  statementBalance: z.number().finite('Statement ending balance must be a finite number.'),
  notes: z.string().max(2000).optional().nullable(),
  format: z.enum(['CSV', 'OFX', 'AUTO']).optional().default('AUTO'),
  rawStatement: z.string().max(524_288, 'Statement payload exceeds 512 KB limit.').optional(),
  lines: z.array(statementLineInputSchema).max(MAX_STATEMENT_LINES).optional(),
  autoMatch: z.boolean().optional().default(true),
});

export const importStatementSchema = z
  .object({
    format: z.enum(['CSV', 'OFX', 'AUTO']).optional().default('AUTO'),
    rawStatement: z.string().max(524_288, 'Statement payload exceeds 512 KB limit.').optional(),
    lines: z.array(statementLineInputSchema).max(MAX_STATEMENT_LINES).optional(),
    autoMatch: z.boolean().optional().default(true),
  })
  .refine(
    (data) => Boolean(data.rawStatement?.trim()) || Boolean(data.lines && data.lines.length > 0),
    'Provide either rawStatement (CSV/OFX) or at least one statement line.'
  );

export const matchLineSchema = z.object({
  journalLineId: z.string().uuid('Invalid journalLineId UUID.').nullable(),
});

export const completeReconciliationSchema = z.object({
  notes: z.string().max(2000).optional(),
});

export const listReconciliationsQuerySchema = z.object({
  bankAccountId: z.string().uuid().optional(),
  status: z.enum(['IN_PROGRESS', 'COMPLETED']).optional(),
  limit: z.coerce.number().int().min(1).max(100).optional(),
  offset: z.coerce.number().int().min(0).optional(),
});

export type CreateReconciliationInput = z.infer<typeof createReconciliationSchema>;
export type ImportStatementInput = z.infer<typeof importStatementSchema>;
export type MatchLineInput = z.infer<typeof matchLineSchema>;
