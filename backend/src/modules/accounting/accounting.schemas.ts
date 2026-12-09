import { z } from 'zod';
import { AccountCategory, GroupRootType, NormalBalance, ReportType } from '@prisma/client';

export const createAccountSchema = z.object({
  code: z.string().min(2, 'Account code must be at least 2 characters'),
  name: z.string().min(2, 'Account name must be at least 2 characters'),
  category: z.nativeEnum(AccountCategory),
  normalBalance: z.nativeEnum(NormalBalance),
  parentId: z.string().uuid().optional(),
  groupId: z.string().uuid().optional(),
  openingBalance: z.number().min(0, 'Opening balance cannot be negative').optional(),
});

export type CreateAccountInput = z.infer<typeof createAccountSchema>;

export const updateAccountSchema = z.object({
  name: z.string().min(2, 'Account name must be at least 2 characters').optional(),
  category: z.nativeEnum(AccountCategory).optional(),
  normalBalance: z.nativeEnum(NormalBalance).optional(),
  groupId: z.string().uuid().optional(),
  isActive: z.boolean().optional(),
});

export type UpdateAccountInput = z.infer<typeof updateAccountSchema>;

export const createAccountGroupSchema = z.object({
  name: z.string().min(2, 'Group name must be at least 2 characters').max(80),
  code: z.string().min(2).max(20).optional().nullable(),
  parentGroupId: z.string().uuid(),
  sortOrder: z.number().int().min(0).max(9999).default(100),
});

export const updateAccountGroupSchema = z.object({
  name: z.string().min(2, 'Group name must be at least 2 characters').max(80).optional(),
  code: z.string().min(2).max(20).optional().nullable(),
  parentGroupId: z.string().uuid().optional(),
  sortOrder: z.number().int().min(0).max(9999).optional(),
  isActive: z.boolean().optional(),
});

export const postManualJournalLineSchema = z.object({
  accountCode: z.string(),
  debit: z.number().min(0).default(0),
  credit: z.number().min(0).default(0),
  description: z.string().optional(),
  partyId: z.string().uuid().optional().nullable(),
  partyLedgerId: z.string().uuid().optional().nullable(),
});

export const manualJournalOperationalLinkSchema = z.object({
  kind: z.enum(['EXPENSE', 'PURCHASE_BILL', 'INVOICE']),
  categoryId: z.string().uuid().optional().nullable(),
  supplierId: z.string().uuid().optional().nullable(),
  customerId: z.string().uuid().optional().nullable(),
  partyId: z.string().uuid().optional().nullable(),
  dueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid dueDate format').optional().nullable(),
});

export const postManualJournalEntrySchema = z.object({
  description: z.string().min(3, 'Description must be at least 3 characters'),
  transactionDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date or datetime format').optional(),
  lines: z.array(postManualJournalLineSchema).min(2, 'At least 2 lines required for double-entry'),
  linkOperational: manualJournalOperationalLinkSchema.optional().nullable(),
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
