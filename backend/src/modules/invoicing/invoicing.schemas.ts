import { z } from 'zod';
import { InvoiceStatus } from '@prisma/client';

export const invoiceLineSchema = z.object({
  productId: z.string().uuid().optional(),
  description: z.string().min(2, 'Description must be at least 2 characters'),
  quantity: z.number().positive('Quantity must be greater than zero'),
  unitPrice: z.number().min(0, 'Unit price cannot be negative'),
  taxRate: z.number().min(0).max(1).default(0.10), // 10% Bahrain standard VAT
});

export const createInvoiceSchema = z.object({
  customerId: z.string().uuid('Customer ID is required'),
  saleId: z.string().uuid().optional(),
  dueDate: z.string().datetime().or(z.string().regex(/^\d{4}-\d{2}-\d{2}$/)),
  lines: z.array(invoiceLineSchema).min(1, 'Invoice must have at least one line item'),
  notes: z.string().optional(),
});

export type CreateInvoiceInput = z.infer<typeof createInvoiceSchema>;

export const updateInvoiceStatusSchema = z.object({
  status: z.nativeEnum(InvoiceStatus),
  amountPaid: z.number().min(0).optional(),
});

export type UpdateInvoiceStatusInput = z.infer<typeof updateInvoiceStatusSchema>;

export const createCustomerSchema = z.object({
  name: z.string().min(2, 'Customer name must be at least 2 characters'),
  email: z.string().email().optional().nullable(),
  phone: z.string().optional().nullable(),
  crNumber: z.string().optional().nullable(), // B2B CR
  vatNumber: z.string().optional().nullable(), // B2B VAT
  address: z.string().optional().nullable(),
});

export type CreateCustomerInput = z.infer<typeof createCustomerSchema>;
