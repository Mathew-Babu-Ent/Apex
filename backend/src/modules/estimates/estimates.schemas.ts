import { z } from 'zod';

export const ESTIMATE_STATUSES = ['DRAFT', 'SENT', 'ACCEPTED', 'DECLINED', 'EXPIRED', 'CONVERTED'] as const;

export const estimateItemSchema = z.object({
  productId: z.string().uuid().optional().nullable(),
  description: z.string().trim().min(2, 'Item description must be at least 2 characters'),
  specifications: z.string().trim().max(4000).optional().nullable(),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitPrice: z.number().min(0, 'Unit price cannot be negative'),
  discountAmount: z.number().min(0, 'Discount cannot be negative').optional().default(0),
  taxRate: z.number().min(0).max(1).optional().default(0.10),
});

export const createEstimateSchema = z.object({
  customerId: z.string().uuid().optional().nullable(),
  orderNumber: z.string().trim().max(100).optional().nullable(),
  subject: z.string().trim().max(250).optional().nullable(),
  issueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid issue date').optional(),
  expiryDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid expiry date'),
  templateFamily: z.string().trim().max(100).optional().default('APEX_MODERN'),
  isTaxInclusive: z.boolean().optional().default(false),
  customerNotes: z.string().trim().max(2000).optional().nullable(),
  terms: z.string().trim().max(4000).optional().nullable(),
  status: z.enum(['DRAFT', 'SENT']).optional().default('DRAFT'),
  items: z.array(estimateItemSchema).min(1, 'Estimate must contain at least one line item'),
});

export type CreateEstimateInput = z.infer<typeof createEstimateSchema>;

export const updateEstimateSchema = z.object({
  customerId: z.string().uuid().optional().nullable(),
  orderNumber: z.string().trim().max(100).optional().nullable(),
  subject: z.string().trim().max(250).optional().nullable(),
  expiryDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid expiry date').optional(),
  templateFamily: z.string().trim().max(100).optional(),
  isTaxInclusive: z.boolean().optional(),
  customerNotes: z.string().trim().max(2000).optional().nullable(),
  terms: z.string().trim().max(4000).optional().nullable(),
  items: z.array(estimateItemSchema).min(1).optional(),
});

export type UpdateEstimateInput = z.infer<typeof updateEstimateSchema>;

export const updateEstimateStatusSchema = z.object({
  status: z.enum(['DRAFT', 'SENT', 'ACCEPTED', 'DECLINED', 'EXPIRED']),
});

export type UpdateEstimateStatusInput = z.infer<typeof updateEstimateStatusSchema>;

export const convertEstimateSchema = z.object({
  dueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid due date').optional(),
  paymentTerms: z.string().trim().max(100).optional(),
  templateFamily: z.string().trim().max(100).optional(),
  notes: z.string().trim().max(1000).optional(),
});

export type ConvertEstimateInput = z.infer<typeof convertEstimateSchema>;

export const listEstimatesQuerySchema = z.object({
  customerId: z.string().uuid().optional(),
  status: z.enum(ESTIMATE_STATUSES).optional(),
  search: z.string().trim().max(120).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional().default(50),
  offset: z.coerce.number().int().min(0).optional().default(0),
});
