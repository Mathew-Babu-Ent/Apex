import { z } from 'zod';

const receiptFileNameSchema = z.string().trim().max(180).nullable().optional();
// Bounded to ~500 KB binary payload so Fastify 1 MiB bodyLimit is respected (STRIDE DoS)
const receiptFileDataSchema = z
  .string()
  .max(750_000, 'Attached receipt file must be under 500 KB')
  .nullable()
  .optional();

export const createExpenseCategorySchema = z.object({
  id: z.string().uuid().optional(),
  name: z.string().trim().min(2, 'Category name must be at least 2 characters'),
  defaultAccountId: z.string().uuid().optional(),
});

export type CreateExpenseCategoryInput = z.infer<typeof createExpenseCategorySchema>;

export const expenseDisbursementEnum = z.enum([
  'CASH',
  'BANK_TRANSFER',
  'PETTY_CASH',
  'CREDIT',
  'EMPLOYEE_REIMBURSABLE',
  'SHAREHOLDER_LOAN',
  'OWNER_CAPITAL',
]);

export const createExpenseSchema = z.object({
  id: z.string().uuid().optional(),
  categoryId: z.string().uuid('Category ID is required'),
  description: z.string().trim().min(2, 'Description must be at least 2 characters'),
  amount: z.number().positive('Expense amount must be positive'),
  taxAmount: z.number().min(0).default(0),
  paymentMethod: expenseDisbursementEnum,
  status: z.enum(['PAID', 'PENDING', 'PARTIALLY_PAID']).optional(),
  expenseDate: z.string().optional(),
  dueDate: z.string().optional().nullable(),
  payeeName: z.string().trim().max(150).optional().nullable(),
  partyId: z.string().uuid().optional().nullable(),
  supplierId: z.string().uuid().optional().nullable(),
  fundedByUserId: z.string().uuid().optional().nullable(),
  fundedByPartyId: z.string().uuid().optional().nullable(),
  fundedByLabel: z.string().trim().max(150).optional().nullable(),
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
  paymentMethod: expenseDisbursementEnum.optional(),
  payeeName: z.string().trim().max(150).optional().nullable(),
  partyId: z.string().uuid().optional().nullable(),
  supplierId: z.string().uuid().optional().nullable(),
  fundedByUserId: z.string().uuid().optional().nullable(),
  fundedByPartyId: z.string().uuid().optional().nullable(),
  fundedByLabel: z.string().trim().max(150).optional().nullable(),
  dueDate: z.string().optional().nullable(),
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
  reasonNote: z.string().trim().max(300).optional(),
});

export type UpdateExpenseInput = z.infer<typeof updateExpenseSchema>;

export const recordExpensePaymentSchema = z.object({
  amount: z.number().positive('Payment amount must be greater than zero'),
  paymentSource: z.enum([
    'CASH',
    'BANK',
    'BANK_TRANSFER',
    'EMPLOYEE_REIMBURSABLE',
    'SHAREHOLDER_LOAN',
    'OWNER_CAPITAL',
  ]),
  fundedByUserId: z.string().uuid().optional().nullable(),
  fundedByPartyId: z.string().uuid().optional().nullable(),
  fundedByLabel: z.string().trim().max(150).optional().nullable(),
  paymentDate: z.string().optional(),
  reference: z.string().trim().max(150).optional().nullable(),
  notes: z.string().trim().max(500).optional().nullable(),
});

export type RecordExpensePaymentInput = z.infer<typeof recordExpensePaymentSchema>;

export const settleReimbursementSchema = z.object({
  liabilityAccountCode: z.enum(['2030', '2040']),
  disbursementSource: z.enum(['CASH', 'BANK_TRANSFER']),
  items: z
    .array(
      z.object({
        sourceType: z.enum(['EXPENSE', 'PURCHASE_BILL', 'EXPENSE_PAYMENT']),
        sourceId: z.string().uuid(),
        amount: z.number().positive().optional(),
      })
    )
    .min(1, 'At least one obligation is required'),
  notes: z.string().trim().max(300).optional().nullable(),
});

export type SettleReimbursementInput = z.infer<typeof settleReimbursementSchema>;

export const createRecurringExpenseSchema = z.object({
  title: z.string().min(2, 'Title must be at least 2 characters'),
  categoryId: z.string().uuid('Category ID is required'),
  description: z.string().min(2, 'Description is required'),
  amount: z.number().positive('Amount must be positive'),
  taxRate: z.number().min(0).max(1).default(0.10),
  paymentSource: z.enum(['CASH', 'BANK']).default('BANK'),
  frequency: z.enum(['DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'YEARLY']).default('MONTHLY'),
  nextExpenseDate: z.string(), // ISO date
  defaultStatus: z.enum(['PAID', 'PENDING']).default('PAID'),
  dueDaysOffset: z.number().int().min(0).max(365).default(0),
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
