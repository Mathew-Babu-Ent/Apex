import { z } from 'zod';
import { VendorCreditStatus } from '@prisma/client';

export const vendorCreditItemSchema = z.object({
  productId: z.string().uuid().optional().nullable(),
  description: z.string().trim().min(2, 'Item description must be at least 2 characters'),
  specifications: z.string().trim().max(4000).optional().nullable(),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitCost: z.number().min(0, 'Unit cost cannot be negative'),
  taxRate: z.number().min(0).max(1).default(0.10),
});

export const createVendorCreditSchema = z.object({
  supplierId: z.string().uuid('Valid supplier ID is required'),
  billId: z.string().uuid().optional().nullable(),
  expenseAccountId: z.string().uuid().optional().nullable(),
  issueDate: z
    .string()
    .refine((v) => !isNaN(Date.parse(v)), 'Invalid date format')
    .optional(),
  reason: z.string().trim().max(500).optional().nullable(),
  notes: z.string().trim().max(2000).optional().nullable(),
  reduceStock: z.boolean().default(false),
  applyToBill: z.boolean().default(true),
  items: z.array(vendorCreditItemSchema).min(1, 'Vendor credit must contain at least one item'),
});

export type CreateVendorCreditInput = z.infer<typeof createVendorCreditSchema>;

export const applyVendorCreditSchema = z.object({
  billId: z.string().uuid('Valid target purchase bill ID is required'),
  amount: z.number().positive('Applied amount must be greater than zero'),
});

export type ApplyVendorCreditInput = z.infer<typeof applyVendorCreditSchema>;

export const refundVendorCreditSchema = z.object({
  amount: z.number().positive('Refund amount must be greater than zero'),
  paymentSource: z.enum(['CASH', 'BANK', 'SPLIT']).default('BANK'),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  notes: z.string().trim().max(500).optional(),
});

export type RefundVendorCreditInput = z.infer<typeof refundVendorCreditSchema>;

export const voidVendorCreditSchema = z.object({
  reason: z.string().trim().max(500).optional(),
});

export type VoidVendorCreditInput = z.infer<typeof voidVendorCreditSchema>;

export const listVendorCreditsQuerySchema = z.object({
  supplierId: z.string().uuid().optional(),
  billId: z.string().uuid().optional(),
  status: z.nativeEnum(VendorCreditStatus).optional(),
  limit: z.coerce.number().int().positive().max(200).optional(),
  offset: z.coerce.number().int().min(0).optional(),
});
