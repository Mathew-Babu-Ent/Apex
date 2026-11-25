import { z } from 'zod';

export const stockPaymentMethodSchema = z.enum(['CASH', 'BANK', 'SPLIT', 'CREDIT']);

export const inlineSupplierSchema = z.object({
  name: z.string().trim().min(2, 'Supplier name is required'),
  contactPerson: z.string().trim().max(120).optional(),
  email: z.string().trim().email('Valid email is required').optional().or(z.literal('')),
  phone: z.string().trim().max(40).optional(),
  vatNumber: z.string().trim().max(40).optional(),
  address: z.string().trim().max(240).optional(),
});

const remindAtSchema = z
  .string()
  .trim()
  .refine((v) => !Number.isNaN(Date.parse(v)), 'Invalid reminder date')
  .nullable()
  .optional();

const receiptFileNameSchema = z.string().trim().max(180).nullable().optional();

// Bounded to ~500 KB binary payload so route stays well under Fastify 1 MiB bodyLimit (STRIDE DoS)
const receiptFileDataSchema = z
  .string()
  .max(750_000, 'Attached invoice/bill file must be under 500 KB')
  .nullable()
  .optional();

export const createProductSchema = z.object({
  name: z.string().trim().min(2, 'Product name is required'),
  description: z.string().trim().max(4000).optional().nullable(),
  sku: z.string().trim().min(3, 'SKU is required').max(40),
  barcode: z.string().trim().max(64).optional(),
  categoryId: z.string().uuid().optional().nullable(),
  categoryName: z.string().trim().min(2).max(80).optional(),
  unit: z.string().trim().default('pcs'),
  purchaseCost: z.number().min(0, 'Purchase cost cannot be negative'),
  sellingPrice: z.number().min(0, 'Selling price cannot be negative'),
  initialStock: z.number().min(0).default(0),
  reorderThreshold: z.number().min(0).default(5),
  taxRate: z.number().min(0).max(1).default(0.10), // 10% Bahrain VAT
  remindAt: remindAtSchema,
  supplierId: z.string().uuid().optional().nullable(),
  inlineSupplier: inlineSupplierSchema.optional(),
  paymentMethod: stockPaymentMethodSchema.default('CASH'),
  discountAmount: z.number().min(0).optional(),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  referenceId: z.string().trim().max(100).optional(),
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
  note: z.string().trim().max(400).optional(),
});

export type CreateProductInput = z.infer<typeof createProductSchema>;

export const updateProductSchema = z.object({
  name: z.string().trim().min(2).optional(),
  description: z.string().trim().max(4000).optional().nullable(),
  sku: z.string().trim().min(3).max(40).optional(),
  barcode: z.string().trim().max(64).optional().nullable(),
  categoryId: z.string().uuid().optional().nullable(),
  unit: z.string().trim().optional(),
  purchaseCost: z.number().min(0).optional(),
  sellingPrice: z.number().min(0).optional(),
  reorderThreshold: z.number().min(0).optional(),
  taxRate: z.number().min(0).max(1).optional(),
  remindAt: remindAtSchema,
  isActive: z.boolean().optional(),
});

export type UpdateProductInput = z.infer<typeof updateProductSchema>;

export const purchaseReceiptSchema = z.object({
  productId: z.string().uuid('Valid Product ID is required'),
  quantityReceived: z.number().positive('Quantity received must be greater than 0'),
  unitCost: z.number().min(0, 'Unit purchase cost cannot be negative'),
  supplierId: z.string().uuid().optional().nullable(),
  inlineSupplier: inlineSupplierSchema.optional(),
  referenceId: z.string().trim().max(100).optional(), // e.g., Supplier Bill #, Delivery Note
  paymentMethod: stockPaymentMethodSchema.default('CASH'),
  discountAmount: z.number().min(0).optional(),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  remindAt: remindAtSchema,
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
  note: z.string().trim().max(400).optional(),
});

export type PurchaseReceiptInput = z.infer<typeof purchaseReceiptSchema>;

export const stockAdjustmentSchema = z.object({
  productId: z.string().uuid('Valid Product ID is required'),
  newQuantity: z.number().min(0, 'Stock quantity cannot be negative'),
  reason: z.enum(['MANUAL_ADJUSTMENT', 'DAMAGE_LOSS']),
  referenceId: z.string().trim().max(100).optional(),
  note: z.string().trim().max(400).optional(),
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
});

export type StockAdjustmentInput = z.infer<typeof stockAdjustmentSchema>;

/**
 * Unified Stock Intake & Movement Endpoint:
 * Supports creating a brand-new product (auto-creating product + initial stock receipt + journal)
 * OR logging stock/adjustment for an existing product in one atomic transaction.
 */
export const unifiedStockLogSchema = z.discriminatedUnion('mode', [
  z.object({
    mode: z.literal('NEW_PRODUCT'),
    name: z.string().trim().min(2, 'Product name is required'),
    description: z.string().trim().max(4000).optional().nullable(),
    sku: z.string().trim().min(3, 'SKU is required').max(40),
    barcode: z.string().trim().max(64).optional(),
    categoryId: z.string().uuid().optional().nullable(),
    categoryName: z.string().trim().min(2).max(80).optional(),
    unit: z.string().trim().default('pcs'),
    purchaseCost: z.number().min(0, 'Purchase cost cannot be negative'),
    sellingPrice: z.number().min(0, 'Selling price cannot be negative'),
    initialStock: z.number().min(0).default(0),
    reorderThreshold: z.number().min(0).default(5),
    taxRate: z.number().min(0).max(1).default(0.10),
    remindAt: remindAtSchema,
    supplierId: z.string().uuid().optional().nullable(),
    inlineSupplier: inlineSupplierSchema.optional(),
    paymentMethod: stockPaymentMethodSchema.default('CASH'),
    discountAmount: z.number().min(0).optional(),
    cashAmount: z.number().min(0).optional(),
    bankAmount: z.number().min(0).optional(),
    referenceId: z.string().trim().max(100).optional(),
    receiptFileName: receiptFileNameSchema,
    receiptFileData: receiptFileDataSchema,
    note: z.string().trim().max(400).optional(),
  }),
  z.object({
    mode: z.literal('EXISTING_PRODUCT'),
    productId: z.string().uuid('Valid Product ID is required'),
    movementType: z.enum(['PURCHASE_RECEIPT', 'MANUAL_ADJUSTMENT', 'DAMAGE_LOSS']).default('PURCHASE_RECEIPT'),
    quantity: z.number().positive('Quantity must be greater than 0').optional(),
    newQuantity: z.number().min(0).optional(),
    unitCost: z.number().min(0).optional(),
    supplierId: z.string().uuid().optional().nullable(),
    inlineSupplier: inlineSupplierSchema.optional(),
    paymentMethod: stockPaymentMethodSchema.default('CASH'),
    discountAmount: z.number().min(0).optional(),
    cashAmount: z.number().min(0).optional(),
    bankAmount: z.number().min(0).optional(),
    referenceId: z.string().trim().max(100).optional(),
    remindAt: remindAtSchema,
    receiptFileName: receiptFileNameSchema,
    receiptFileData: receiptFileDataSchema,
    note: z.string().trim().max(400).optional(),
  }),
]);

export type UnifiedStockLogInput = z.infer<typeof unifiedStockLogSchema>;

export const updateStockMovementSchema = z.object({
  quantity: z.number().optional(), // Positive for purchase receipt, signed or delta for adjustment
  costPerUnit: z.number().min(0).optional(),
  paymentMethod: stockPaymentMethodSchema.optional(),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  referenceId: z.string().trim().max(100).optional().nullable(),
  supplierId: z.string().uuid().optional().nullable(),
  note: z.string().trim().max(400).optional().nullable(),
  receiptFileName: receiptFileNameSchema,
  receiptFileData: receiptFileDataSchema,
  reasonNote: z.string().trim().max(300).optional(),
});

export type UpdateStockMovementInput = z.infer<typeof updateStockMovementSchema>;

export const createSupplierSchema = z.object({
  name: z.string().trim().min(2, 'Supplier company name is required'),
  contactPerson: z.string().trim().optional(),
  email: z.string().trim().email('Valid email is required').optional().or(z.literal('')),
  phone: z.string().trim().optional(),
  vatNumber: z.string().trim().optional(),
  address: z.string().trim().optional(),
});

export type CreateSupplierInput = z.infer<typeof createSupplierSchema>;

export const updateSupplierSchema = createSupplierSchema.partial();

export type UpdateSupplierInput = z.infer<typeof updateSupplierSchema>;

export const createCategorySchema = z.object({
  name: z.string().trim().min(2, 'Category name is required'),
  parentId: z.string().uuid().optional(),
});

export type CreateCategoryInput = z.infer<typeof createCategorySchema>;
