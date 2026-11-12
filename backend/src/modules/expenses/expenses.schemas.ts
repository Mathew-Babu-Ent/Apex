import { z } from 'zod';

const receiptFileNameSchema = z.string().trim().max(180).nullable().optional();
// Bounded to ~500 KB binary payload so Fastify 1 MiB bodyLimit is respected (STRIDE DoS)
const receiptFileDataSchema = z
  .string()
  .max(750_000, 'Attached receipt file must be under 500 KB')
  .nullable()
  .optional();

export const createExpenseCategorySchema = z.object({
  name: z.string().trim().min(2, 'Category name must be at least 2 characters'),
  defaultAccountId: z.string().uuid().optional(),
});

export type CreateExpenseCategoryInput = z.infer<typeof createExpenseCategorySchema>;

export const createExpenseSchema = z.object({
  categoryId: z.string().uuid('Category ID is required'),
  description: z.string().trim().min(2, 'Description must be at least 2 characters'),
  amount: z.number().positive('Expense amount must be positive'),
  taxAmount: z.number().min(0).default(0),
  paymentMethod: z.enum(['CASH', 'BANK_TRANSFER', 'PETTY_CASH']),
  expenseDate: z.string().optional(),
  supplierId: z.string().uuid().optional(),
  receiptUrl: z.string().url().optional(),
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
});

export type CreateExpenseInput = z.infer<typeof createExpenseSchema>;

export const updateExpenseSchema = z.object({
  categoryId: z.string().uuid().optional(),
  description: z.string().trim().min(2).optional(),
  amount: z.number().positive().optional(),
  taxAmount: z.number().min(0).optional(),
  paymentMethod: z.enum(['CASH', 'BANK_TRANSFER', 'PETTY_CASH']).optional(),
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
  reasonNote: z.string().trim().max(300).optional(),
});

export type UpdateExpenseInput = z.infer<typeof updateExpenseSchema>;

export const createRecurringExpenseSchema = z.object({
  title: z.string().min(2, 'Title must be at least 2 characters'),
  categoryId: z.string().uuid('Category ID is required'),
  description: z.string().min(2, 'Description is required'),
  amount: z.number().positive('Amount must be positive'),
  taxRate: z.number().min(0).max(1).default(0.10),
  paymentSource: z.enum(['CASH', 'BANK']).default('BANK'),
  frequency: z.enum(['DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'YEARLY']).default('MONTHLY'),
  nextExpenseDate: z.string(), // ISO date
});

export type CreateRecurringExpenseInput = z.infer<typeof createRecurringExpenseSchema>;

export const updateRecurringExpenseSchema = z.object({
  title: z.string().min(2).optional(),
  description: z.string().optional(),
  amount: z.number().positive().optional(),
  paymentSource: z.enum(['CASH', 'BANK']).optional(),
  frequency: z.enum(['DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'YEARLY']).optional(),
  nextExpenseDate: z.string().optional(),
  status: z.enum(['ACTIVE', 'PAUSED', 'CANCELLED']).optional(),
});

export type UpdateRecurringExpenseInput = z.infer<typeof updateRecurringExpenseSchema>;
