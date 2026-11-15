import { z } from 'zod';

export const createPurchaseBillItemSchema = z.object({
  productId: z.string().uuid().optional(),
  description: z.string().min(1, 'Item description is required'),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitCost: z.number().min(0, 'Unit cost cannot be negative'),
  taxRate: z.number().min(0).max(1).default(0.10), // Default 10% VAT
});

export type CreatePurchaseBillItemInput = z.infer<typeof createPurchaseBillItemSchema>;

export const createPurchaseBillSchema = z.object({
  supplierId: z.string().uuid('Valid supplier ID is required'),
  billDate: z.string().optional(),
  dueDate: z.string().optional(),
  paymentSource: z.enum(['CASH', 'BANK', 'CREDIT']).default('CREDIT'),
  expenseAccountId: z.string().uuid().optional(),
  notes: z.string().optional(),
  items: z.array(createPurchaseBillItemSchema).min(1, 'At least one item is required in a purchase bill'),
});

export type CreatePurchaseBillInput = z.infer<typeof createPurchaseBillSchema>;

export const recordBillPaymentSchema = z.object({
  amount: z.number().positive('Payment amount must be greater than zero'),
  paymentSource: z.enum(['CASH', 'BANK', 'SPLIT']),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  paymentDate: z.string().optional(),
  notes: z.string().optional(),
});

export type RecordBillPaymentInput = z.infer<typeof recordBillPaymentSchema>;
