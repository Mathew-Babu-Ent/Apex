import { z } from 'zod';
import { CreditNoteStatus } from '@prisma/client';

export const creditNoteItemSchema = z.object({
  productId: z.string().uuid().optional().nullable(),
  description: z.string().trim().min(2, 'Item description must be at least 2 characters'),
  specifications: z.string().trim().max(4000).optional().nullable(),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitPrice: z.number().min(0, 'Unit price cannot be negative'),
  taxRate: z.number().min(0).max(1).default(0.10),
});

export const createCreditNoteSchema = z.object({
  invoiceId: z.string().uuid().optional().nullable(),
  customerId: z.string().uuid().optional().nullable(),
  issueDate: z
    .string()
    .refine((v) => !isNaN(Date.parse(v)), 'Invalid date format')
    .optional(),
  reason: z.string().trim().max(500).optional().nullable(),
  notes: z.string().trim().max(2000).optional().nullable(),
  templateFamily: z.string().trim().max(100).default('APEX_MODERN'),
  restockItems: z.boolean().default(false),
  applyToInvoice: z.boolean().default(true),
  items: z.array(creditNoteItemSchema).min(1, 'Credit note must contain at least one item'),
});

export type CreateCreditNoteInput = z.infer<typeof createCreditNoteSchema>;

export const applyCreditNoteSchema = z.object({
  invoiceId: z.string().uuid('Valid target invoice ID is required'),
  amount: z.number().positive('Applied amount must be greater than zero'),
});

export type ApplyCreditNoteInput = z.infer<typeof applyCreditNoteSchema>;

export const refundCreditNoteSchema = z.object({
  amount: z.number().positive('Refund amount must be greater than zero'),
  paymentMethod: z.enum(['CASH', 'BANK', 'SPLIT']).default('BANK'),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  notes: z.string().trim().max(500).optional(),
});

export type RefundCreditNoteInput = z.infer<typeof refundCreditNoteSchema>;

export const voidCreditNoteSchema = z.object({
  reason: z.string().trim().max(500).optional(),
});

export type VoidCreditNoteInput = z.infer<typeof voidCreditNoteSchema>;

export const listCreditNotesQuerySchema = z.object({
  customerId: z.string().uuid().optional(),
  invoiceId: z.string().uuid().optional(),
  status: z.nativeEnum(CreditNoteStatus).optional(),
  limit: z.coerce.number().int().positive().max(200).optional(),
  offset: z.coerce.number().int().min(0).optional(),
});
