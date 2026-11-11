import { z } from 'zod';
import { StockMovementType } from '@prisma/client';

export const createProductSchema = z.object({
  name: z.string().min(2, 'Product name must be at least 2 characters'),
  sku: z.string().min(2, 'SKU must be at least 2 characters'),
  barcode: z.string().optional(),
  categoryId: z.string().uuid().optional(),
  unit: z.string().default('pcs'),
  purchaseCost: z.number().min(0, 'Purchase cost must be non-negative').default(0),
  sellingPrice: z.number().min(0, 'Selling price must be non-negative'),
  initialStock: z.number().min(0).default(0),
  reorderThreshold: z.number().min(0).default(5),
  taxRate: z.number().min(0).max(1).default(0.10), // 10% Bahrain VAT
});

export type CreateProductInput = z.infer<typeof createProductSchema>;

export const updateProductSchema = z.object({
  name: z.string().min(2).optional(),
  sku: z.string().min(2).optional(),
  barcode: z.string().optional().nullable(),
  categoryId: z.string().uuid().optional().nullable(),
  unit: z.string().optional(),
  sellingPrice: z.number().min(0).optional(),
  reorderThreshold: z.number().min(0).optional(),
  taxRate: z.number().min(0).max(1).optional(),
  isActive: z.boolean().optional(),
});

export type UpdateProductInput = z.infer<typeof updateProductSchema>;

export const purchaseReceiptSchema = z.object({
  productId: z.string().uuid(),
  quantityReceived: z.number().positive('Quantity received must be greater than zero'),
  unitCost: z.number().min(0, 'Unit cost must be non-negative'),
  supplierId: z.string().uuid().optional(),
  referenceId: z.string().optional(),
});

export type PurchaseReceiptInput = z.infer<typeof purchaseReceiptSchema>;

export const createSupplierSchema = z.object({
  name: z.string().min(2, 'Supplier name must be at least 2 characters'),
  contactPerson: z.string().optional(),
  email: z.string().email().optional().or(z.literal('')),
  phone: z.string().optional(),
  vatNumber: z.string().optional(),
  address: z.string().optional(),
});

export type CreateSupplierInput = z.infer<typeof createSupplierSchema>;

export const updateSupplierSchema = z.object({
  name: z.string().min(2).optional(),
  contactPerson: z.string().optional(),
  email: z.string().email().optional().or(z.literal('')),
  phone: z.string().optional(),
  vatNumber: z.string().optional(),
  address: z.string().optional(),
});

export type UpdateSupplierInput = z.infer<typeof updateSupplierSchema>;

export const stockAdjustmentSchema = z.object({
  productId: z.string().uuid(),
  newQuantity: z.number().min(0, 'Stock quantity cannot be negative'),
  reason: z.enum(['MANUAL_ADJUSTMENT', 'DAMAGE_LOSS']),
  note: z.string().optional(),
});

export type StockAdjustmentInput = z.infer<typeof stockAdjustmentSchema>;

export const createCategorySchema = z.object({
  name: z.string().min(2, 'Category name must be at least 2 characters'),
  parentId: z.string().uuid().optional(),
});

export type CreateCategoryInput = z.infer<typeof createCategorySchema>;
