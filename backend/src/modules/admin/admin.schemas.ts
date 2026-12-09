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

export const provisionTenantSchema = z
  .object({
    companyName: z.string().trim().min(2).max(160),
    legalName: z.string().trim().min(2).max(160).optional(),
    crNumber: z.string().trim().max(64).optional(),
    vatNumber: z.string().trim().max(64).optional(),
    address: z.string().trim().max(240).optional(),
    ownerEmail: z.string().trim().email('Valid owner email is required').max(160),
    planId: z.enum(['plan_starter', 'plan_growth', 'plan_enterprise']).default('plan_growth'),
    billingCycle: z.enum(['MONTHLY', 'ANNUAL']).default('MONTHLY'),
    status: z.enum(['ACTIVE', 'TRIAL']).default('ACTIVE'),
    onboardingRequestId: z.string().uuid().optional(),
  })
  .strict();

export const updateOnboardingRequestSchema = z
  .object({
    status: z.enum(['PENDING', 'REJECTED']),
  })
  .strict();
