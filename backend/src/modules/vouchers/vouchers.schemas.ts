import { z } from 'zod';

export const voucherPaymentMethodSchema = z.enum(['CASH', 'BANK', 'SPLIT']);

export const createReceiptVoucherSchema = z.object({
  customerId: z.string().uuid().optional().nullable(),
  invoiceId: z.string().uuid().optional().nullable(),
  allocations: z
    .array(
      z.object({
        invoiceId: z.string().uuid(),
        amount: z.number().positive('Allocation amount must be positive'),
      })
    )
    .optional(),
  issueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date').optional(),
  paymentMethod: voucherPaymentMethodSchema.default('BANK'),
  amount: z.number().positive('Receipt voucher amount must be greater than zero'),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  receivedFrom: z.string().trim().max(200).optional().nullable(),
  reference: z.string().trim().max(150).optional().nullable(),
  notes: z.string().trim().max(1000).optional().nullable(),
});

export type CreateReceiptVoucherInput = z.infer<typeof createReceiptVoucherSchema>;

export const createPaymentVoucherSchema = z.object({
  supplierId: z.string().uuid().optional().nullable(),
  billId: z.string().uuid().optional().nullable(),
  expenseId: z.string().uuid().optional().nullable(),
  allocations: z
    .array(
      z.object({
        billId: z.string().uuid(),
        amount: z.number().positive('Allocation amount must be positive'),
      })
    )
    .optional(),
  expenseAllocations: z
    .array(
      z.object({
        expenseId: z.string().uuid(),
        amount: z.number().positive('Allocation amount must be positive'),
      })
    )
    .optional(),
  expenseAccountId: z.string().uuid().optional().nullable(),
  issueDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid date').optional(),
  paymentMethod: voucherPaymentMethodSchema.default('BANK'),
  amount: z.number().positive('Payment voucher amount must be greater than zero'),
  cashAmount: z.number().min(0).optional(),
  bankAmount: z.number().min(0).optional(),
  paidTo: z.string().trim().max(200).optional().nullable(),
  reference: z.string().trim().max(150).optional().nullable(),
  notes: z.string().trim().max(1000).optional().nullable(),
});

export type CreatePaymentVoucherInput = z.infer<typeof createPaymentVoucherSchema>;

export const voidVoucherSchema = z.object({
  reason: z.string().trim().max(300).optional(),
});

export const listVouchersQuerySchema = z.object({
  customerId: z.string().uuid().optional(),
  supplierId: z.string().uuid().optional(),
  invoiceId: z.string().uuid().optional(),
  billId: z.string().uuid().optional(),
  status: z.enum(['POSTED', 'VOID']).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional().default(50),
  offset: z.coerce.number().int().min(0).optional().default(0),
});
