import { z } from 'zod';

const isoDateString = z
  .string()
  .trim()
  .refine((val) => !Number.isNaN(Date.parse(val)), {
    message: 'Must be a valid ISO date string (YYYY-MM-DD)',
  });

export const openingTrialBalanceLineSchema = z
  .object({
    accountCode: z.string().trim().min(1).max(32),
    accountName: z.string().trim().max(160).optional(),
    debit: z.coerce.number().min(0).max(999_999_999.999).default(0),
    credit: z.coerce.number().min(0).max(999_999_999.999).default(0),
    memo: z.string().trim().max(240).optional(),
  })
  .strict();

export const openingTrialBalanceSchema = z
  .object({
    cutOffDate: isoDateString,
    description: z.string().trim().max(240).optional(),
    plugToOpeningBalanceEquity: z.boolean().default(true),
    lines: z.array(openingTrialBalanceLineSchema).min(1).max(500),
  })
  .strict();

export const subledgerRowSchema = z
  .object({
    kind: z.enum(['CUSTOMER', 'SUPPLIER']),
    name: z.string().trim().min(1).max(160),
    email: z.string().trim().max(160).optional(),
    phone: z.string().trim().max(64).optional(),
    vatNumber: z.string().trim().max(64).optional(),
    openingBalance: z.coerce.number().min(0).max(999_999_999.999),
    referenceNumber: z.string().trim().max(64).optional(),
    dueDate: isoDateString.optional(),
  })
  .strict();

export const importSubledgersSchema = z
  .object({
    cutOffDate: isoDateString,
    postAccountingEntry: z.boolean().default(true),
    rows: z.array(subledgerRowSchema).min(1).max(500),
  })
  .strict();

export const inventoryImportRowSchema = z
  .object({
    sku: z.string().trim().min(1).max(64),
    name: z.string().trim().min(1).max(160),
    barcode: z.string().trim().max(64).optional(),
    categoryName: z.string().trim().max(120).optional(),
    unit: z.string().trim().min(1).max(32).default('pcs'),
    quantity: z.coerce.number().min(0).max(999_999_999.999),
    purchaseCost: z.coerce.number().min(0).max(999_999_999.999),
    sellingPrice: z.coerce.number().min(0).max(999_999_999.999).default(0),
    reorderThreshold: z.coerce.number().min(0).max(999_999_999.999).default(5),
    taxRate: z.coerce.number().min(0).max(1).default(0.1),
  })
  .strict();

export const importInventorySchema = z
  .object({
    cutOffDate: isoDateString,
    postAccountingEntry: z.boolean().default(true),
    rows: z.array(inventoryImportRowSchema).min(1).max(500),
  })
  .strict();

export const categorizedExpenseRowSchema = z
  .object({
    expenseDate: isoDateString,
    description: z.string().trim().min(1).max(300),
    sourceCategory: z.string().trim().max(120).optional(),
    targetCategoryName: z.string().trim().min(1).max(120),
    accountCode: z.string().trim().max(32).optional(),
    amount: z.coerce.number().positive().max(999_999_999.999),
    taxAmount: z.coerce.number().min(0).max(999_999_999.999).default(0),
    paymentMethod: z.enum(['CASH', 'BANK_TRANSFER', 'PETTY_CASH']).default('BANK_TRANSFER'),
    saveRuleKeyword: z.string().trim().min(2).max(120).optional(),
  })
  .strict();

export const importCategorizedExpensesSchema = z
  .object({
    cutOffDate: isoDateString.optional(),
    rows: z.array(categorizedExpenseRowSchema).min(1).max(500),
  })
  .strict();

export const categorizeBankLineSchema = z
  .object({
    reconciliationId: z.string().uuid(),
    lineId: z.string().uuid(),
    accountCode: z.string().trim().min(1).max(32),
    categoryName: z.string().trim().max(120).optional(),
    description: z.string().trim().min(1).max(300).optional(),
    hasVat: z.boolean().default(false),
    createExpenseRecord: z.boolean().default(true),
    saveRuleKeyword: z.string().trim().min(2).max(120).optional(),
  })
  .strict();

export const createRuleSchema = z
  .object({
    keyword: z.string().trim().min(2).max(120),
    categoryName: z.string().trim().min(1).max(120),
    accountCode: z.string().trim().min(1).max(32),
    defaultHasVat: z.boolean().default(false),
    paymentMethod: z.enum(['CASH', 'BANK_TRANSFER', 'PETTY_CASH']).default('BANK_TRANSFER'),
  })
  .strict();

export type OpeningTrialBalanceInput = z.infer<typeof openingTrialBalanceSchema>;
export type ImportSubledgersInput = z.infer<typeof importSubledgersSchema>;
export type ImportInventoryInput = z.infer<typeof importInventorySchema>;
export type ImportCategorizedExpensesInput = z.infer<typeof importCategorizedExpensesSchema>;
export type CategorizeBankLineInput = z.infer<typeof categorizeBankLineSchema>;
export type CreateRuleInput = z.infer<typeof createRuleSchema>;
