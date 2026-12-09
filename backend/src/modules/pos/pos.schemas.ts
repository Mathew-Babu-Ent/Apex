import { z } from 'zod';

export const openSessionSchema = z.object({
  openingFloat: z.number().min(0, 'Opening float cannot be negative').default(0),
});

export type OpenSessionInput = z.infer<typeof openSessionSchema>;

export const closeSessionSchema = z.object({
  closingCash: z.number().min(0, 'Closing counted cash cannot be negative'),
});

export type CloseSessionInput = z.infer<typeof closeSessionSchema>;

export const cartItemSchema = z.object({
  productId: z.string().uuid(),
  quantity: z.number().positive('Quantity must be greater than zero'),
  discount: z.number().min(0).default(0),
});

export const paymentSplitSchema = z.object({
  method: z.enum(['CASH', 'CARD', 'BENEFIT_PAY', 'CREDIT']),
  amount: z.number().positive('Payment amount must be greater than zero'),
  reference: z.string().optional(),
});

export const checkoutSchema = z.object({
  sessionId: z.string().uuid().optional(),
  customerId: z.string().uuid().optional(),
  items: z.array(cartItemSchema).min(1, 'Cart must contain at least one item'),
  payments: z.array(paymentSplitSchema).min(1, 'At least one payment method is required'),
  discountTotal: z.number().min(0).default(0),
});

export type CheckoutInput = z.infer<typeof checkoutSchema>;

export const refundItemSchema = z.object({
  productId: z.string().uuid(),
  quantity: z.number().positive('Return quantity must be greater than zero'),
});

export const refundSaleSchema = z.object({
  items: z.array(refundItemSchema).min(1, 'Select at least one item to return'),
  refundMethod: z.enum(['CASH', 'CARD', 'BENEFIT_PAY', 'CREDIT']).default('CASH'),
  restockItems: z.boolean().default(true),
  reason: z.string().max(300).optional(),
});

export type RefundSaleInput = z.infer<typeof refundSaleSchema>;
