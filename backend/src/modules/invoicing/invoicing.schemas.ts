import { z } from 'zod';
import { InvoiceStatus } from '@prisma/client';

export const customerCategorySchema = z.enum(['CUSTOMER', 'CORPORATE', 'TAB']);

export const invoiceLineSchema = z.object({
  productId: z.string().uuid().optional(),
  description: z.string().min(2, 'Description must be at least 2 characters'),
  specifications: z.string().trim().max(4000).optional().nullable(),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitPrice: z.number().min(0, 'Unit price cannot be negative'),
  taxRate: z.number().min(0).max(1).default(0.10), // 10% Bahrain standard VAT
});

export const inlineCustomerSchema = z.object({
  name: z.string().trim().min(2, 'Customer name must be at least 2 characters'),
  category: customerCategorySchema.default('CUSTOMER'),
  email: z.string().email().optional().nullable().or(z.literal('')),
  phone: z.string().optional().nullable(),
  crNumber: z.string().optional().nullable(),
  vatNumber: z.string().optional().nullable(),
  address: z.string().optional().nullable(),
});

export const createInvoiceSchema = z.object({
  customerId: z.string().uuid().optional().nullable(),
  inlineCustomer: inlineCustomerSchema.optional(),
  saleId: z.string().uuid().optional(),
  dueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date or datetime format').optional().nullable(),
  orderNumber: z.string().trim().max(100).optional().nullable(),
  subject: z.string().trim().max(250).optional().nullable(),
  paymentTerms: z.string().trim().max(100).optional().nullable(),
  templateFamily: z.string().trim().max(100).optional().nullable(),
  isTaxInclusive: z.boolean().optional(),
  customerNotes: z.string().trim().max(2000).optional().nullable(),
  termsAndConditions: z.string().trim().max(4000).optional().nullable(),
  lines: z.array(invoiceLineSchema).min(1, 'Invoice must have at least one line item'),
  notes: z.string().optional(),
});

export type CreateInvoiceInput = z.infer<typeof createInvoiceSchema>;

export const cancelInvoiceSchema = z.object({
  reason: z.string().trim().max(300).optional(),
});

export type CancelInvoiceInput = z.infer<typeof cancelInvoiceSchema>;

export const revertInvoicePaymentSchema = z.object({
  reason: z.string().trim().max(300).optional(),
});

export type RevertInvoicePaymentInput = z.infer<typeof revertInvoicePaymentSchema>;

export const updateInvoiceSchema = z.object({
  customerId: z.string().uuid().optional().nullable(),
  dueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date or datetime format').optional().nullable(),
  orderNumber: z.string().trim().max(100).optional().nullable(),
  subject: z.string().trim().max(250).optional().nullable(),
  paymentTerms: z.string().trim().max(100).optional().nullable(),
  templateFamily: z.string().trim().max(100).optional().nullable(),
  isTaxInclusive: z.boolean().optional(),
  customerNotes: z.string().trim().max(2000).optional().nullable(),
  termsAndConditions: z.string().trim().max(4000).optional().nullable(),
  lines: z.array(invoiceLineSchema).min(1, 'Invoice must have at least one line item').optional(),
  notes: z.string().optional(),
  reversePayments: z.boolean().optional().default(false),
});

export type UpdateInvoiceInput = z.infer<typeof updateInvoiceSchema>;

export const updateInvoiceStatusSchema = z.object({
  status: z.nativeEnum(InvoiceStatus),
  amountPaid: z.number().min(0).optional(),
  paymentMethod: z.enum(['CASH', 'BANK', 'SPLIT']).default('BANK'),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
});

export type UpdateInvoiceStatusInput = z.infer<typeof updateInvoiceStatusSchema>;

export const createCustomerSchema = z.object({
  name: z.string().trim().min(2, 'Customer name must be at least 2 characters'),
  category: customerCategorySchema.default('CUSTOMER'),
  email: z.string().email().optional().nullable().or(z.literal('')),
  phone: z.string().optional().nullable(),
  crNumber: z.string().optional().nullable(), // B2B CR
  vatNumber: z.string().optional().nullable(), // B2B VAT
  address: z.string().optional().nullable(),
  notes: z.string().max(400).optional().nullable(),
  payablesBalance: z.number().min(0).default(0),
});

export type CreateCustomerInput = z.infer<typeof createCustomerSchema>;

export const updateCustomerSchema = createCustomerSchema.partial().extend({
  isActive: z.boolean().optional(),
});

export type UpdateCustomerInput = z.infer<typeof updateCustomerSchema>;

export const customerTabTransactionSchema = z.object({
  action: z.enum(['CHARGE', 'COLLECT_PAYMENT', 'ADD_PAYABLE', 'SETTLE_PAYABLE']),
  amount: z.number().positive('Amount must be greater than zero'),
  paymentMethod: z.enum(['CASH', 'BANK']).default('CASH'),
  description: z.string().trim().max(300).optional(),
});

export type CustomerTabTransactionInput = z.infer<typeof customerTabTransactionSchema>;
