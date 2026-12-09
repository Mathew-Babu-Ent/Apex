import { z } from 'zod';

export const registerCompanySchema = z.object({
  companyName: z.string().min(2, 'Company name must be at least 2 characters'),
  legalName: z.string().optional(),
  crNumber: z.string().optional(), // Bahrain CR
  vatNumber: z.string().optional(), // Bahrain VAT
  address: z.string().optional(),
  ownerFullName: z.string().min(2, 'Full name must be at least 2 characters'),
  ownerEmail: z.string().email('Valid email is required'),
  ownerPassword: z.string().min(8, 'Password must be at least 8 characters'),
  ownerPhone: z.string().optional(),
});

export type RegisterCompanyInput = z.infer<typeof registerCompanySchema>;

export const updateUserProfileSchema = z.object({
  fullName: z.string().min(2).optional(),
  phone: z.string().optional(),
});

export type UpdateUserProfileInput = z.infer<typeof updateUserProfileSchema>;

export const updateCompanySettingsSchema = z.object({
  name: z.string().min(2).optional(),
  legalName: z.string().optional(),
  crNumber: z.string().optional(),
  vatNumber: z.string().optional(),
  address: z.string().optional(),
  timezone: z.string().optional(),
  fiscalYearStartMonth: z.coerce.number().int().min(1).max(12).optional(),
  fiscalYearStartDay: z.coerce.number().int().min(1).max(31).optional(),
  skuPrefix: z
    .string()
    .trim()
    .toUpperCase()
    .regex(/^[A-Z]{2,6}$/, 'SKU prefix must be 2 to 6 uppercase letters (e.g. PR)')
    .optional(),
  invoiceSettings: z.record(z.any()).optional(),
});

export type UpdateCompanySettingsInput = z.infer<typeof updateCompanySettingsSchema>;

export const loginSchema = z.object({
  email: z.string().email('Valid email is required'),
  password: z.string().min(1, 'Password is required'),
  companyId: z.string().uuid().optional(), // Optional if user has only 1 company
  totpCode: z.string().regex(/^\d{6}$/, 'TOTP verification code must be 6 digits').optional(),
});

export type LoginInput = z.infer<typeof loginSchema>;

export const setupMfaSchema = z.object({
  currentTotpCode: z.string().regex(/^\d{6}$/, 'Current TOTP code must be 6 digits').optional(),
});

export const mfaVerifySchema = z.object({
  token: z.string().length(6, 'TOTP token must be 6 digits'),
});

export type MfaVerifyInput = z.infer<typeof mfaVerifySchema>;
