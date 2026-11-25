import { z } from 'zod';

export const DELIVERY_NOTE_STATUSES = ['PENDING', 'DISPATCHED', 'DELIVERED', 'CANCELLED'] as const;

export const deliveryNoteItemSchema = z.object({
  productId: z.string().uuid().optional().nullable(),
  description: z.string().trim().min(1, 'Item description is required'),
  specifications: z.string().trim().max(4000).optional().nullable(),
  orderedQty: z.number().positive('Ordered quantity must be positive'),
  dispatchedQty: z.number().min(0, 'Dispatched quantity cannot be negative'),
});

export const createDeliveryNoteSchema = z
  .object({
    invoiceId: z.string().uuid().optional().nullable(),
    customerId: z.string().uuid().optional().nullable(),
    deliveryDate: z.string().refine((v) => !isNaN(Date.parse(v)), 'Invalid delivery date').optional(),
    shippingAddress: z.string().trim().max(500).optional().nullable(),
    driverName: z.string().trim().max(150).optional().nullable(),
    vehicleNumber: z.string().trim().max(80).optional().nullable(),
    notes: z.string().trim().max(1000).optional().nullable(),
    items: z.array(deliveryNoteItemSchema).optional(),
  })
  .refine(
    (data) => Boolean(data.invoiceId) || (Array.isArray(data.items) && data.items.length > 0),
    { message: 'Either invoiceId or at least one packing item is required.' }
  );

export type CreateDeliveryNoteInput = z.infer<typeof createDeliveryNoteSchema>;

export const updateDeliveryNoteStatusSchema = z.object({
  status: z.enum(DELIVERY_NOTE_STATUSES),
  receivedByName: z.string().trim().max(150).optional().nullable(),
});

export type UpdateDeliveryNoteStatusInput = z.infer<typeof updateDeliveryNoteStatusSchema>;

export const listDeliveryNotesQuerySchema = z.object({
  invoiceId: z.string().uuid().optional(),
  customerId: z.string().uuid().optional(),
  status: z.enum(DELIVERY_NOTE_STATUSES).optional(),
  search: z.string().trim().max(120).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional().default(50),
  offset: z.coerce.number().int().min(0).optional().default(0),
});
