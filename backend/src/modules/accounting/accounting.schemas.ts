import { z } from 'zod';
import { AccountCategory, NormalBalance } from '@prisma/client';

export const createAccountSchema = z.object({
  code: z.string().min(2, 'Account code must be at least 2 characters'),
  name: z.string().min(2, 'Account name must be at least 2 characters'),
  category: z.nativeEnum(AccountCategory),
  normalBalance: z.nativeEnum(NormalBalance),
  parentId: z.string().uuid().optional(),
  openingBalance: z.number().min(0, 'Opening balance cannot be negative').optional(),
});

export type CreateAccountInput = z.infer<typeof createAccountSchema>;

export const updateAccountSchema = z.object({
  name: z.string().min(2, 'Account name must be at least 2 characters').optional(),
  category: z.nativeEnum(AccountCategory).optional(),
  normalBalance: z.nativeEnum(NormalBalance).optional(),
  isActive: z.boolean().optional(),
});

export type UpdateAccountInput = z.infer<typeof updateAccountSchema>;

export const postManualJournalLineSchema = z.object({
  accountCode: z.string(),
  debit: z.number().min(0).default(0),
  credit: z.number().min(0).default(0),
  description: z.string().optional(),
});

export const postManualJournalEntrySchema = z.object({
  description: z.string().min(3, 'Description must be at least 3 characters'),
  transactionDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date or datetime format').optional(),
  lines: z.array(postManualJournalLineSchema).min(2, 'At least 2 lines required for double-entry'),
});

export type PostManualJournalEntryInput = z.infer<typeof postManualJournalEntrySchema>;

export const reverseJournalEntrySchema = z.object({
  reason: z.string().min(3, 'A clear reason for reversal is required'),
});

export type ReverseJournalEntryInput = z.infer<typeof reverseJournalEntrySchema>;

export const editJournalEntrySchema = z.object({
  description: z.string().min(3).optional(),
  transactionDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date or datetime format').optional(),
  lines: z.array(postManualJournalLineSchema).min(2, 'At least 2 lines required for double-entry'),
  reasonNote: z.string().min(3, 'A reason note is required for editing a posted journal entry'),
});

export type EditJournalEntrySchemaInput = z.infer<typeof editJournalEntrySchema>;

export const liquidityTransferSchema = z.object({
  fromAccountCode: z.string().min(2, 'Source account code required'),
  toAccountCode: z.string().min(2, 'Destination account code required'),
  amount: z.number().positive('Transfer amount must be positive'),
  description: z.string().optional(),
});

export type LiquidityTransferSchemaInput = z.infer<typeof liquidityTransferSchema>;
