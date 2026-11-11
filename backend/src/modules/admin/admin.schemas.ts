import { z } from 'zod';

export const adminLoginSchema = z.object({
  email: z.string().email('Valid administrator email is required'),
  password: z.string().min(1, 'Password is required'),
  totpCode: z.string().regex(/^\d{6}$/, 'TOTP code must be 6 digits').optional(),
});

export const adminMfaSetupSchema = z.object({
  currentTotpCode: z.string().regex(/^\d{6}$/, 'Current TOTP code must be 6 digits').optional(),
});

export const adminMfaVerifySchema = z.object({
  token: z.string().regex(/^\d{6}$/, 'TOTP token must be 6 digits'),
});

export const updateTenantStatusSchema = z.object({
  status: z.enum(['ACTIVE', 'TRIAL', 'PAST_DUE', 'SUSPENDED', 'CANCELLED']),
  reason: z.string().optional(),
});

export const updateSubscriptionSchema = z.object({
  planId: z.string().min(1),
  planName: z.string().min(1),
  billingCycle: z.enum(['MONTHLY', 'ANNUAL']),
  additionalTrialDays: z.number().int().optional(),
});

export const broadcastAnnouncementSchema = z.object({
  title: z.string().min(3),
  message: z.string().min(5),
  level: z.enum(['INFO', 'WARNING', 'CRITICAL']),
  targetAudience: z.enum(['ALL', 'ACTIVE', 'TRIAL']).default('ALL'),
});
