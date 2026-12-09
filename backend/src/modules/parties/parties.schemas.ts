import { z } from 'zod';

const optionalTrimmedString = z
  .string()
  .trim()
  .max(500)
  .optional()
  .nullable()
  .transform((v) => (v && v.length > 0 ? v : null));

export const customerProfileInputSchema = z.object({
  creditLimit: z.coerce.number().min(0).max(10000000).optional().default(0),
  paymentTerms: z.string().trim().max(100).optional(),
  paymentTermsDays: z.coerce.number().int().min(0).max(3650).optional(),
  allowCredit: z.boolean().optional().default(true),
  allowTab: z.boolean().optional().default(false),
});

export const supplierProfileInputSchema = z.object({
  paymentTerms: z.string().trim().max(100).optional(),
  paymentTermsDays: z.coerce.number().int().min(0).max(3650).optional(),
});

export const createPartySchema = z
  .object({
    name: z.string().trim().min(1, 'Party name is required').max(200),
    partyType: z.enum(['INDIVIDUAL', 'COMPANY']).default('COMPANY'),
    email: z
      .string()
      .trim()
      .email('Invalid email address')
      .optional()
      .nullable()
      .or(z.literal(''))
      .transform((v) => (v && v.length > 0 ? v.toLowerCase() : null)),
    phone: optionalTrimmedString,
    crNumber: optionalTrimmedString,
    vatNumber: optionalTrimmedString,
    address: optionalTrimmedString,
    notes: optionalTrimmedString,
    isCustomer: z.boolean().default(false),
    isSupplier: z.boolean().default(false),
    customerProfile: customerProfileInputSchema.optional(),
    supplierProfile: supplierProfileInputSchema.optional(),
  })
  .refine((d) => d.isCustomer || d.isSupplier, {
    message: 'Select at least one relationship: Customer or Supplier.',
    path: ['isCustomer'],
  });

export const updatePartySchema = z.object({
  name: z.string().trim().min(1).max(200).optional(),
  partyType: z.enum(['INDIVIDUAL', 'COMPANY']).optional(),
  email: z
    .string()
    .trim()
    .email('Invalid email address')
    .optional()
    .nullable()
    .or(z.literal(''))
    .transform((v) => (v === undefined ? undefined : v && v.length > 0 ? v.toLowerCase() : null)),
  phone: z
    .string()
    .trim()
    .max(500)
    .optional()
    .nullable()
    .transform((v) => (v === undefined ? undefined : v && v.length > 0 ? v : null)),
  crNumber: z
    .string()
    .trim()
    .max(500)
    .optional()
    .nullable()
    .transform((v) => (v === undefined ? undefined : v && v.length > 0 ? v : null)),
  vatNumber: z
    .string()
    .trim()
    .max(500)
    .optional()
    .nullable()
    .transform((v) => (v === undefined ? undefined : v && v.length > 0 ? v : null)),
  address: z
    .string()
    .trim()
    .max(500)
    .optional()
    .nullable()
    .transform((v) => (v === undefined ? undefined : v && v.length > 0 ? v : null)),
  notes: z
    .string()
    .trim()
    .max(1000)
    .optional()
    .nullable()
    .transform((v) => (v === undefined ? undefined : v && v.length > 0 ? v : null)),
  isActive: z.boolean().optional(),
  isCustomer: z.boolean().optional(),
  isSupplier: z.boolean().optional(),
  customerProfile: customerProfileInputSchema.optional(),
  supplierProfile: supplierProfileInputSchema.optional(),
});

export const checkDuplicatePartySchema = z.object({
  name: z.string().trim().max(200).optional(),
  phone: z.string().trim().max(100).optional(),
  email: z.string().trim().max(200).optional(),
  crNumber: z.string().trim().max(100).optional(),
  vatNumber: z.string().trim().max(100).optional(),
  excludePartyId: z.string().uuid().optional(),
});

export const linkPartyRoleSchema = z.object({
  role: z.enum(['CUSTOMER', 'SUPPLIER']),
  customerProfile: customerProfileInputSchema.optional(),
  supplierProfile: supplierProfileInputSchema.optional(),
});

export type CreatePartyInput = z.infer<typeof createPartySchema>;
export type UpdatePartyInput = z.infer<typeof updatePartySchema>;
export type CheckDuplicatePartyInput = z.infer<typeof checkDuplicatePartySchema>;
export type LinkPartyRoleInput = z.infer<typeof linkPartyRoleSchema>;
