import { z } from 'zod';

export const createPurchaseBillItemSchema = z.object({
  productId: z.string().uuid().optional(),
  description: z.string().min(1, 'Item description is required'),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitCost: z.number().min(0, 'Unit cost cannot be negative'),
  taxRate: z.number().min(0).max(1).default(0.10), // Default 10% VAT
});

export type CreatePurchaseBillItemInput = z.infer<typeof createPurchaseBillItemSchema>;

export const createPurchaseBillSchema = z
  .object({
    supplierId: z.string().uuid('Valid supplier ID is required').optional(),
    partyId: z.string().uuid('Valid party ID is required').optional(),
    newSupplier: z
      .object({
        name: z.string().trim().min(2, 'Supplier name must be at least 2 characters'),
        phone: z.string().trim().max(40).optional(),
        email: z.string().trim().email().optional().or(z.literal('')),
        vatNumber: z.string().trim().max(40).optional(),
      })
      .optional(),
    billDate: z.string().optional(),
    dueDate: z.string().optional(),
    paymentSource: z.enum(['CASH', 'BANK', 'CREDIT']).default('CREDIT'),
    fundingSource: z
      .enum([
        'CASH',
        'BANK_TRANSFER',
        'CREDIT',
        'EMPLOYEE_REIMBURSABLE',
        'SHAREHOLDER_LOAN',
        'OWNER_CAPITAL',
      ])
      .optional(),
    fundedByUserId: z.string().uuid().optional().nullable(),
    fundedByPartyId: z.string().uuid().optional().nullable(),
    fundedByLabel: z.string().trim().max(150).optional().nullable(),
    expenseAccountId: z.string().uuid().optional(),
    notes: z.string().optional(),
    items: z.array(createPurchaseBillItemSchema).min(1, 'At least one item is required in a purchase bill'),
  })
  .superRefine((data, ctx) => {
    if (!data.supplierId && !data.partyId && !data.newSupplier) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ['supplierId'],
        message: 'Either an existing supplier/party or new supplier details are required',
      });
    }
  });

export type CreatePurchaseBillInput = z.infer<typeof createPurchaseBillSchema>;

export const recordBillPaymentSchema = z.object({
  amount: z.number().positive('Payment amount must be greater than zero'),
  paymentSource: z.enum([
    'CASH',
    'BANK',
    'SPLIT',
    'EMPLOYEE_REIMBURSABLE',
    'SHAREHOLDER_LOAN',
    'OWNER_CAPITAL',
  ]),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  fundedByUserId: z.string().uuid().optional().nullable(),
  fundedByPartyId: z.string().uuid().optional().nullable(),
  fundedByLabel: z.string().trim().max(150).optional().nullable(),
  paymentDate: z.string().optional(),
  notes: z.string().optional(),
});

export type RecordBillPaymentInput = z.infer<typeof recordBillPaymentSchema>;

export const updatePurchaseBillSchema = z.object({
  supplierId: z.string().uuid('Valid supplier ID is required').optional(),
  billDate: z.string().optional(),
  dueDate: z.string().optional(),
  expenseAccountId: z.string().uuid().optional().nullable(),
  notes: z.string().optional().nullable(),
  items: z
    .array(createPurchaseBillItemSchema)
    .min(1, 'At least one item is required in a purchase bill')
    .optional(),
});

export type UpdatePurchaseBillInput = z.infer<typeof updatePurchaseBillSchema>;

export const billReasonSchema = z.object({
  reason: z.string().max(500).optional(),
});
