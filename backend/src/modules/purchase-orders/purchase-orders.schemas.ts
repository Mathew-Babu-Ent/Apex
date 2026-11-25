import { z } from 'zod';

export const PO_STATUSES = [
  'DRAFT',
  'ISSUED',
  'PARTIALLY_RECEIVED',
  'RECEIVED',
  'BILLED',
  'CANCELLED',
] as const;

export const purchaseOrderItemSchema = z.object({
  productId: z.string().uuid().optional().nullable(),
  description: z.string().trim().min(1, 'Item description is required'),
  specifications: z.string().trim().max(4000).optional().nullable(),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitCost: z.number().min(0, 'Unit cost cannot be negative'),
  taxRate: z.number().min(0).max(1).optional().default(0.10),
});

export const createPurchaseOrderSchema = z.object({
  supplierId: z.string().uuid('Valid supplier ID is required'),
  expenseAccountId: z.string().uuid().optional().nullable(),
  orderDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid order date').optional(),
  expectedDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid expected date').optional().nullable(),
  notes: z.string().trim().max(2000).optional().nullable(),
  terms: z.string().trim().max(4000).optional().nullable(),
  status: z.enum(['DRAFT', 'ISSUED']).optional().default('ISSUED'),
  items: z.array(purchaseOrderItemSchema).min(1, 'Purchase Order must have at least one item'),
});

export type CreatePurchaseOrderInput = z.infer<typeof createPurchaseOrderSchema>;

export const updatePurchaseOrderSchema = z.object({
  supplierId: z.string().uuid().optional(),
  expenseAccountId: z.string().uuid().optional().nullable(),
  expectedDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid expected date').optional().nullable(),
  notes: z.string().trim().max(2000).optional().nullable(),
  terms: z.string().trim().max(4000).optional().nullable(),
  items: z.array(purchaseOrderItemSchema).min(1).optional(),
});

export type UpdatePurchaseOrderInput = z.infer<typeof updatePurchaseOrderSchema>;

export const updatePurchaseOrderStatusSchema = z.object({
  status: z.enum(['DRAFT', 'ISSUED', 'PARTIALLY_RECEIVED', 'RECEIVED', 'CANCELLED']),
});

export type UpdatePurchaseOrderStatusInput = z.infer<typeof updatePurchaseOrderStatusSchema>;

export const convertPurchaseOrderSchema = z.object({
  paymentSource: z.enum(['CREDIT', 'CASH', 'BANK']).optional().default('CREDIT'),
  billDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid bill date').optional(),
  dueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid due date').optional(),
  expenseAccountId: z.string().uuid().optional().nullable(),
  updateStock: z.boolean().optional().default(true),
  notes: z.string().trim().max(1000).optional(),
});

export type ConvertPurchaseOrderInput = z.infer<typeof convertPurchaseOrderSchema>;

export const listPurchaseOrdersQuerySchema = z.object({
  supplierId: z.string().uuid().optional(),
  status: z.enum(PO_STATUSES).optional(),
  search: z.string().trim().max(120).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional().default(50),
  offset: z.coerce.number().int().min(0).optional().default(0),
});
